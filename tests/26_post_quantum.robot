*** Settings ***
Documentation    Post-quantum key exchange of the user tunnel: off by default, and required on request
Resource    roadwarrior.resource
Suite Teardown    Clean up the post-quantum test

*** Variables ***
${OLD_GROUPS}    tls-groups X25519
${OLD_TLS}       tls-version-max 1.2

*** Test Cases ***
Check if the older clients connect while the switch is off
    ${config} =    Run task    module/${module_id}/get-configuration    {}
    Should Be Equal    ${config}[require_post_quantum]    ${FALSE}
    ${config} =    Configuration    certificate    require_post_quantum=false
    Run module action    configure-module    ${config}
    ${config} =    Run task    module/${module_id}/get-configuration    {}
    Should Be Equal    ${config}[require_post_quantum]    ${FALSE}
    Run module action    add-account    {"name": "pq1"}
    Save profile    pq1
    Save older profile    pq1    pq1-x25519    ${OLD_GROUPS}
    Save older profile    pq1    pq1-tls12    ${OLD_TLS}
    ${conf} =    Server configuration
    Should Not Contain    ${conf}    tls-groups
    Set Suite Variable    ${conf_off}    ${conf}
    Connect kept client    pq1
    Client key agreement is    X25519MLKEM768
    Remove kept client
    Connect kept client    pq1-x25519
    Client key agreement is    x25519
    Remove kept client
    Connect kept client    pq1-tls12
    Client uses TLS 1.2
    Remove kept client

Check if the switch restarts the user server once and refuses the older clients
    ${since} =    Node time
    ${id} =    Start id of the user server
    ${config} =    Configuration    certificate    require_post_quantum=true
    Run module action    configure-module    ${config}
    Wait Until Keyword Succeeds    60s    3s    Server is running
    ${after} =    Start id of the user server
    Should Not Be Equal    ${after}    ${id}
    Wait Until Keyword Succeeds    10s    1s    User server started times since    ${since}    1
    ${config} =    Run task    module/${module_id}/get-configuration    {}
    Should Be Equal    ${config}[require_post_quantum]    ${TRUE}
    ${conf} =    Server configuration
    Should Contain X Times    ${conf}    ${PQ_LINE}    1
    # The same profile as before the save: the users get no new one
    Wait Until Keyword Succeeds    60s    5s    Connect kept client    pq1
    Client key agreement is    X25519MLKEM768
    Remove kept client
    Older client is refused    pq1-x25519    no suitable key share    ${since}
    Older client is refused    pq1-tls12    no shared cipher    ${since}

Check if a save without the field keeps it on and restarts nothing
    ${since} =    Node time
    ${id} =    Start id of the user server
    ${config} =    Configuration    certificate
    Run module action    configure-module    ${config}
    ${config} =    Run task    module/${module_id}/get-configuration    {}
    Should Be Equal    ${config}[require_post_quantum]    ${TRUE}
    ${after} =    Start id of the user server
    Should Be Equal    ${after}    ${id}
    User server started times since    ${since}    0
    ${conf} =    Server configuration
    Should Contain X Times    ${conf}    ${PQ_LINE}    1
    Connect kept client    pq1
    Client key agreement is    X25519MLKEM768
    Remove kept client
    Older client is refused    pq1-x25519    no suitable key share    ${since}

Check if turning the switch off lets the older clients back
    ${since} =    Node time
    ${id} =    Start id of the user server
    ${config} =    Configuration    certificate    require_post_quantum=false
    Run module action    configure-module    ${config}
    Wait Until Keyword Succeeds    60s    3s    Server is running
    ${after} =    Start id of the user server
    Should Not Be Equal    ${after}    ${id}
    Wait Until Keyword Succeeds    10s    1s    User server started times since    ${since}    1
    ${config} =    Run task    module/${module_id}/get-configuration    {}
    Should Be Equal    ${config}[require_post_quantum]    ${FALSE}
    ${conf} =    Server configuration
    Should Be Equal    ${conf}    ${conf_off}    server.conf is not the one of the switch off
    Wait Until Keyword Succeeds    60s    5s    Connect kept client    pq1
    Client key agreement is    X25519MLKEM768
    Remove kept client
    Connect kept client    pq1-x25519
    Client key agreement is    x25519
    Remove kept client
    Connect kept client    pq1-tls12
    Client uses TLS 1.2
    Remove kept client

*** Keywords ***
Clean up the post-quantum test
    Remove kept client
    # Off again, with no lan_access: 27_lan_access needs it unset
    ${config} =    Configuration    certificate    require_post_quantum=false
    Execute Command    api-cli run module/${module_id}/configure-module --data '${config}'
    Execute Command    api-cli run module/${module_id}/remove-account --data '{"name": "pq1"}'
    Execute Command    rm -f /root/rw-pq1.ovpn /root/rw-pq1-x25519.ovpn /root/rw-pq1-tls12.ovpn
