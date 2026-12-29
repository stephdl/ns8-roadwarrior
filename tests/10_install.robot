*** Settings ***
Documentation    Install and configure the module
Resource    roadwarrior.resource

*** Test Cases ***
Check if roadwarrior is installed correctly
    Put File    ${CURDIR}/vpn-client.sh    /root/vpn-client.sh
    # The update scenario starts from the release published in the stephdl forge,
    # and moves it to the image under test once the hub and its spoke run
    IF    '${SCENARIO}' == 'update'
        Enable the stephdl forge
        ${image} =    Set Variable    roadwarrior
    ELSE
        ${image} =    Set Variable    ${IMAGE_URL}
    END
    ${output}  ${rc} =    Execute Command    add-module ${image} 1
    ...    return_rc=True
    Should Be Equal As Integers    ${rc}  0
    &{output} =    Evaluate    ${output}
    Set Global Variable    ${module_id}    ${output.module_id}
    ${ip} =    Execute Command    ip -4 route get 1.1.1.1 | grep -o 'src [0-9.]*' | cut -d' ' -f2
    Set Global Variable    ${node_ip}    ${ip}
    ${image} =    Execute Command    runagent -m ${module_id} printenv ROADWARRIOR_SERVER_IMAGE
    Set Global Variable    ${client_image}    ${image}
    ${name} =    Execute Command    runagent -m ${module_id} printenv OVPN_TUN
    Set Global Variable    ${tun}    ${name}

Check if invalid settings are refused
    ${error} =    Validation error of    configure-module    {"host": "${node_ip}", "port": 11950, "network": "8.8.8.0/24", "auth_mode": "certificate"}
    Should Be Equal    ${error}    network_not_allowed
    ${error} =    Validation error of    configure-module    {"host": "${node_ip}", "port": 11950, "network": "10.66.0.0/24", "auth_mode": "certificate", "totp_required": true}
    Should Be Equal    ${error}    totp_needs_password

Check if roadwarrior can be configured with certificates only
    ${config} =    Configuration    certificate
    Run module action    configure-module    ${config}
    ${output} =    Execute Command    runagent -m ${module_id} systemctl --user is-active openvpn-hub openvpn-hub-server openvpn-hub-dns openvpn-s2s openvpn-spoke
    Should Be Equal    ${output}    active\nactive\nactive\nactive\nactive
    # The node tun is the spoke of the hub: its prefix covers the users network
    ${output} =    Execute Command    ip -4 -o addr show ${tun}
    Should Contain    ${output}    10.66.1.2/23
    ${rc} =    Execute Command    firewall-cmd --info-service=${module_id} | grep -q 11950/udp
    ...    return_rc=True  return_stdout=False
    Should Be Equal As Integers    ${rc}  0

Check if the spoke of the hub joined the link
    ${spokes} =    Run module action    list-spokes
    ${spokes} =    Evaluate    json.loads($spokes)    modules=json
    Should Be Equal    ${spokes}[0][module_id]    ${module_id}
    Should Be Equal    ${spokes}[0][ip]    10.66.1.2
    Wait Until Keyword Succeeds    60s    3s    Spoke is connected

Update roadwarrior to the image under test
    Skip If    '${SCENARIO}' != 'update'    scenario is ${SCENARIO}, nothing to update
    ${config} =    Run task    module/${module_id}/get-configuration    {}
    ${ca} =    Fingerprint    ca.crt
    # A client of the stable release records what it gets, to compare after the update
    Run module action    add-account    {"name": "rwupdate"}
    Save profile    rwupdate
    Connect kept client    rwupdate
    ${pushed} =    Pushed options
    ${rc} =    Execute Command
    ...    api-cli run update-module --data '{"force":true,"module_url":"${IMAGE_URL}","instances":["${module_id}"]}'
    ...    return_rc=True  return_stdout=False
    Should Be Equal As Integers    ${rc}  0
    ${image} =    Module environment    IMAGE_URL
    Should Be Equal    ${image}    ${IMAGE_URL}
    # The next suites run the client from the server image of the new release
    ${image} =    Module environment    ROADWARRIOR_SERVER_IMAGE
    Set Global Variable    ${client_image}    ${image}
    Wait Until Keyword Succeeds    60s    3s    Server is running
    # Only the settings the stable release had: a new release may add keys
    ${after} =    Run task    module/${module_id}/get-configuration    {}
    FOR    ${key}    IN    host    port    network    auth_mode    user_domain    totp_required    expose_samba    expose_ssh    mode
        Should Be Equal    ${after}[${key}]    ${config}[${key}]    ${key} changed during the update
    END
    Should Be Equal    ${after}[full_tunnel]    ${FALSE}
    # The stable release has no such setting: an update leaves it off
    Should Be Equal    ${after}[require_post_quantum]    ${FALSE}
    Should Be Empty    ${after}[lan_networks]
    Should Be Equal    ${after}[lan_state]    off
    # A hub without a list is off after the update, with no step of the user
    Should Not Be True    ${after}[lan_access]
    ${ca_after} =    Fingerprint    ca.crt
    Should Be Equal    ${ca_after}    ${ca}    the update must keep the CA
    ${output} =    Execute Command    runagent -m ${module_id} systemctl --user is-active openvpn-hub openvpn-hub-server openvpn-hub-dns openvpn-s2s openvpn-spoke
    Should Be Equal    ${output}    active\nactive\nactive\nactive\nactive
    # The update restarted every server: the next save must not drop the users
    ${rc} =    Execute Command    runagent -m ${module_id} test ! -e ovpn/restart-needed
    ...    return_rc=True  return_stdout=False
    Should Be Equal As Integers    ${rc}  0
    Wait Until Keyword Succeeds    60s    3s    Spoke is connected
    Connect kept client    rwupdate
    ${pushed_after} =    Pushed options
    Should Be Equal    ${pushed_after}    ${pushed}    the update changed the routes or the DNS of the clients
    # The stable release may not know the field: read it only after the update
    ${account} =    Account in list    rwupdate
    Should Be Equal    ${account}[expires_at]    ${EMPTY}
    Should Not Be True    ${account}[expired]
    # An account of the stable release has no right saved: both are given
    Should Be Equal    ${account}[allow_internet]    ${TRUE}
    Should Be Equal    ${account}[allow_lan]    ${TRUE}
    # 30_password changes the login mode, which needs no account left
    [Teardown]    Remove the update account

Check if invalid LAN networks are refused
    # The stable release of the update scenario ignores the field: run once the image under test is in place
    ${cluster_net} =    Execute Command    redis-cli get cluster/network
    Should Not Be Empty    ${cluster_net}
    FOR    ${network}    ${expected}    IN
    ...    rwci-junk    invalid_lan_network
    ...    192.168.1.5/24    invalid_lan_network
    ...    fd00:1::/64    invalid_lan_network
    ...    8.8.8.0/24    lan_network_not_private
    ...    169.254.0.0/16    lan_network_not_private
    ...    10.66.0.128/25    lan_network_overlap
    ...    10.66.1.0/24    lan_network_overlap
    ...    ${cluster_net}    lan_network_overlap
        ${config} =    Configuration    certificate    lan_networks=["192.168.141.0/24", "${network}"]
        ${error} =    LAN validation error of    ${config}
        Should Be Equal    ${error}[error]    ${expected}    ${network}
        Should Be Equal    ${error}[value]    ${network}    the error must name the bad entry
    END
    ${networks} =    Evaluate    json.dumps(["192.168.%d.0/24" % i for i in range(100, 121)])    modules=json
    ${config} =    Configuration    certificate    lan_networks=${networks}
    ${error} =    LAN validation error of    ${config}
    Should Be Equal    ${error}[error]    too_many_lan_networks
    ${config} =    Configuration    certificate    lan_access=true
    ${error} =    LAN validation error of    ${config}
    Should Be Equal    ${error}[error]    lan_networks_required
    # The control: turning on with no list sent must find no saved list to open
    ${saved} =    Run task    module/${module_id}/get-configuration    {}
    Should Be Empty    ${saved}[lan_networks]
    ${config} =    Configuration    certificate    lan_networks=${NONE}    lan_access=true
    ${error} =    LAN validation error of    ${config}
    Should Be Equal    ${error}[error]    lan_networks_required
    # The form of each entry is checked even with the access off
    ${config} =    Configuration    certificate    lan_networks=["rwci-junk"]    lan_access=false
    ${error} =    LAN validation error of    ${config}
    Should Be Equal    ${error}[error]    invalid_lan_network
    Should Be Equal    ${error}[value]    rwci-junk

Check if the hub gives the URL of cluster-admin through the VPN
    # The single node of the test is the leader
    ${output} =    Run module action    get-configuration
    Should Contain    ${output}    "cluster_admin_url": "https://10.66.1.2/cluster-admin/"

Check if the hub reaches the node through the link
    ${output} =    Execute Command    runagent -m ${module_id} podman exec openvpn-server wget -q -S -O /dev/null http://10.66.1.2/ 2>&1 | head -1
    Should Contain    ${output}    HTTP/
    ${output} =    Execute Command    runagent -m ${module_id} podman exec openvpn-s2s nft list chain inet roadwarrior forward
    Should Contain    ${output}    iifname "tunrw" oifname "tuns2s" accept

Check if the hub refuses an unknown node
    ${error} =    Validation error of    add-spoke    {"module_id": "roadwarrior999", "csr": "-----BEGIN CERTIFICATE REQUEST-----"}
    Should Be Equal    ${error}    module_not_found

Check if the hub signs only a request named after the node
    # A single node has no other roadwarrior instance: give the hub a fake one to sign for
    Execute Command    redis-cli hset cluster/module_node roadwarrior999 1 && redis-cli hset module/roadwarrior999/environment MODULE_UUID 00000000-0000-0000-0000-000000000999
    ${csr} =    Execute Command    openssl req -new -newkey ec -pkeyopt ec_paramgen_curve:secp384r1 -nodes -keyout /dev/null -subj /CN=not-the-uuid 2>/dev/null | python3 -c 'import json,sys; print(json.dumps(sys.stdin.read()))'
    ${error} =    Validation error of    add-spoke    {"module_id": "roadwarrior999", "csr": ${csr}}
    Should Be Equal    ${error}    csr_mismatch
    ${spokes} =    Run module action    list-spokes
    Should Not Contain    ${spokes}    roadwarrior999
    [Teardown]    Execute Command    redis-cli hdel cluster/module_node roadwarrior999 && redis-cli del module/roadwarrior999/environment

Check if the SSH port of the node is found
    ${output} =    Run module action    get-configuration
    Should Contain    ${output}    "ssh_ports": ["22/tcp"]

*** Keywords ***
LAN validation error of
    [Documentation]    The first error of a refused configure-module, checked to be on the lan_networks field
    [Arguments]    ${config}
    ${output}  ${rc} =    Execute Command    api-cli run module/${module_id}/configure-module --data '${config}'
    ...    return_rc=True
    Should Not Be Equal As Integers    ${rc}  0    configure-module should fail
    ${errors} =    Evaluate    json.loads($output)    modules=json
    Should Be Equal    ${errors}[0][field]    lan_networks
    RETURN    ${errors}[0]

Remove the update account
    Remove kept client
    IF    '${SCENARIO}' == 'update'
        Execute Command    api-cli run module/${module_id}/remove-account --data '{"name": "rwupdate"}'
    END

Spoke is connected
    ${spokes} =    Run module action    list-spokes
    ${spokes} =    Evaluate    json.loads($spokes)    modules=json
    Should Be True    ${spokes}[0][connected]
