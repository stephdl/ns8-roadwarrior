*** Settings ***
Documentation    Backup and in place restore keep the PKI and the accounts
Resource    roadwarrior.resource

*** Variables ***
${LAN_NETWORK}    192.168.141.0/24

*** Test Cases ***
Turn on the full tunnel, the post-quantum switch and list a LAN before the backup
    # Off, not on: a lost value reads as on, so only off can show the loss
    # The post-quantum switch is the other way: a lost value reads as off, so only on can show the loss
    ${config} =    Configuration    certificate_password    rwci.test    full_tunnel=true    lan_networks=["${LAN_NETWORK}"]    lan_access=false    require_post_quantum=true
    Run module action    configure-module    ${config}

Set an end date and remove the LAN right of rwci before the backup
    Set end date    rwci    ${FAR_END}
    # Off, not on: a lost right reads as given
    Set rights    rwci    true    false

Record the PKI before the backup
    ${ca} =    Fingerprint    ca.crt
    ${cert} =    Fingerprint    issued/rwci.crt
    ${accounts} =    Run module action    list-accounts
    # rwci connected in 30_password: the restart of the full tunnel or the write every 30 seconds saves it
    ${address} =    Wait Until Keyword Succeeds    60s    3s    Address of rwci is saved
    ${uuid} =    Module environment    MODULE_UUID
    ${node} =    Module environment    NODE_ID
    Set Suite Variable    ${ca_sum}    ${ca}
    Set Suite Variable    ${cert_sum}    ${cert}
    Set Suite Variable    ${accounts_before}    ${accounts}
    Set Suite Variable    ${address_before}    ${address}
    Set Suite Variable    ${module_uuid}    ${uuid}
    Set Suite Variable    ${module_node}    ${node}
    Set Suite Variable    ${old_module_id}    ${module_id}

Back up roadwarrior
    # A repository URL must be unique: reuse the one of the node if it exists
    ${ip} =    Execute Command    redis-cli hget node/${module_node}/vpn ip_address
    ${url} =    Set Variable    webdav:http://${ip.strip()}:4694
    ${repos} =    Run task    cluster/list-backup-repositories    {}
    ${found} =    Evaluate    [r['id'] for r in $repos['repositories'] if r['url'] == $url]
    IF    ${found}
        Set Suite Variable    ${repository}    ${found}[0]
        Set Suite Variable    ${repository_created}    ${FALSE}
    ELSE
        ${out} =    Run task    cluster/add-backup-repository
        ...    {"provider":"cluster","name":"roadwarrior-test","url":"${url}","password":"","parameters":{}}
        Set Suite Variable    ${repository}    ${out}[id]
        Set Suite Variable    ${repository_created}    ${TRUE}
    END
    # run-backup skips a disabled backup: enable it on a far schedule
    ${bid} =    Run task    cluster/add-backup
    ...    {"name":"roadwarrior-test","instances":["${module_id}"],"repository":"${repository}","schedule":"*-12-31 03:17:00","retention":1,"enabled":true}
    Set Suite Variable    ${backup_id}    ${bid}
    Run task    cluster/run-backup    {"id":${backup_id}}
    ${snapshots} =    Run task    cluster/read-backup-snapshots
    ...    {"repository":"${repository}","path":"roadwarrior/${module_uuid}"}
    Should Not Be Empty    ${snapshots}
    Set Suite Variable    ${snapshot}    ${snapshots}[-1][id]

Restore roadwarrior in place
    ${out} =    Run task    cluster/restore-module
    ...    {"repository":"${repository}","path":"roadwarrior/${module_uuid}","snapshot":"${snapshot}","node":${module_node},"replace":true}
    Should Be Equal    ${out}[module_uuid]    ${module_uuid}
    Should Not Be Equal    ${out}[module_id]    ${old_module_id}
    Set Global Variable    ${module_id}    ${out}[module_id]
    ${name} =    Module environment    OVPN_TUN
    Set Global Variable    ${tun}    ${name}
    ${rc} =    Execute Command    runagent -m ${old_module_id} true
    ...    return_rc=True    return_stdout=False
    Should Not Be Equal As Integers    ${rc}    0    ${old_module_id} must be gone after a replace

Check if the restore keeps the CA, the certificates and the accounts
    # The copy starts once the replaced instance is gone, through the module-removed event
    Wait Until Keyword Succeeds    120 seconds    5 seconds    Server is running
    ${ca} =    Fingerprint    ca.crt
    Should Be Equal    ${ca}    ${ca_sum}
    ${cert} =    Fingerprint    issued/rwci.crt
    Should Be Equal    ${cert}    ${cert_sum}
    ${accounts} =    Run module action    list-accounts
    Should Contain    ${accounts}    "name": "rwci"
    Should Contain    ${accounts}    "totp_enrolled": true

Check if the restore keeps the end date and the rights of the account
    Wait Until Keyword Succeeds    120 seconds    5 seconds    Server is running
    ${account} =    Account in list    rwci
    Should Be Equal    ${account}[expires_at]    ${FAR_END}
    Should Be Equal    ${account}[allow_internet]    ${TRUE}
    Should Be Equal    ${account}[allow_lan]    ${FALSE}
    ${output} =    Execute Command    runagent -m ${module_id} podman exec openvpn-server cat /run/ovpn/expiry.json
    ${expiry} =    Evaluate    json.loads($output)    modules=json
    ${seconds} =    Seconds of    ${FAR_END}
    Should Be Equal As Integers    ${expiry}[rwci]    ${seconds}
    ${output} =    Execute Command    runagent -m ${module_id} podman exec openvpn-server cat /run/ovpn/rights.json
    ${rights} =    Evaluate    json.loads($output)    modules=json
    Should Be Equal    ${rights}[rwci]    ${{ {"allow_internet": True, "allow_lan": False} }}
    [Teardown]    Clear the end date and the rights of rwci

Check if the restore keeps the full tunnel
    Wait Until Keyword Succeeds    120 seconds    5 seconds    Server is running
    ${config} =    Run task    module/${module_id}/get-configuration    {}
    Should Be Equal    ${config}[full_tunnel]    ${TRUE}
    Wait Until Keyword Succeeds    30 seconds    3 seconds    Exit rules are loaded

Check if the restore keeps the post-quantum switch
    Wait Until Keyword Succeeds    120 seconds    5 seconds    Server is running
    ${since} =    Node time
    ${config} =    Run task    module/${module_id}/get-configuration    {}
    Should Be Equal    ${config}[require_post_quantum]    ${TRUE}
    ${value} =    Module environment    OVPN_REQUIRE_POST_QUANTUM
    Should Be Equal    ${value}    True
    ${conf} =    Server configuration
    Should Contain X Times    ${conf}    ${PQ_LINE}    1
    Save older profile    rwci    rwci-x25519    tls-groups X25519
    Older client is refused    rwci-x25519    no suitable key share    ${since}    rwci '${USER_PASSWORD}'
    [Teardown]    Execute Command    rm -f /root/rw-rwci-x25519.ovpn

Check if the restore keeps the LAN networks
    Wait Until Keyword Succeeds    120 seconds    5 seconds    Server is running
    ${config} =    Run task    module/${module_id}/get-configuration    {}
    Should Be Equal    ${config}[lan_networks]    ${{ [$LAN_NETWORK] }}
    Should Not Be True    ${config}[lan_access]
    Should Be Equal    ${config}[lan_state]    off
    # The kept list opens alone: the other settings are those of the backup
    ${config} =    Configuration    certificate_password    rwci.test    full_tunnel=true    lan_networks=${NONE}    lan_access=true
    Run module action    configure-module    ${config}
    Wait Until Keyword Succeeds    60 seconds    3 seconds    LAN is open

Check if the restore keeps the VPN address of the account
    Wait Until Keyword Succeeds    120 seconds    5 seconds    Server is running
    ${address} =    Saved address of    rwci
    Should Be Equal    ${address}    ${address_before}

Check if a profile made before the backup still connects
    Wait Until Keyword Succeeds    120 seconds    5 seconds    Server is running
    # The account has an authenticator: the client gets the code challenge, which proves
    # the server accepted the old certificate and the password
    ${output} =    Connect client    rwci    rwci '${USER_PASSWORD}'
    Should Contain    ${output}    CRV1

Remove the test backup
    Run task    cluster/remove-backup    {"id":${backup_id}}
    IF    ${repository_created}
        Run task    cluster/remove-backup-repository    {"id":"${repository}"}
    END

*** Keywords ***
Clear the end date and the rights of rwci
    Execute Command    api-cli run module/${module_id}/set-account-expiry --data '{"name": "rwci", "expires_at": ""}'
    Execute Command    api-cli run module/${module_id}/set-account-rights --data '{"name": "rwci", "allow_internet": true, "allow_lan": true}'

Address of rwci is saved
    ${address} =    Saved address of    rwci
    Should Match Regexp    ${address}    ^rwci,10\\.66\\.0\\.[0-9]+(,|$)
    RETURN    ${address}

Exit rules are loaded
    ${output} =    Execute Command    runagent -m ${module_id} podman exec openvpn-server nft list chain inet roadwarrior exit
    Should Contain    ${output}    accept
    ${output} =    Execute Command    runagent -m ${module_id} podman exec openvpn-server nft list chain inet roadwarrior exit_nat
    Should Contain    ${output}    masquerade

LAN is open
    ${config} =    Run task    module/${module_id}/get-configuration    {}
    Should Be Equal    ${config}[lan_state]    open
