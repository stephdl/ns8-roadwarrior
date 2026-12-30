*** Settings ***
Documentation    Password logins against a user domain, authenticator and login history
Resource    roadwarrior.resource

*** Variables ***
${OLD_GROUPS}    tls-groups X25519

*** Test Cases ***
Check if roadwarrior can check domain passwords
    # openldap is a core module, out of the Software Center list: take its last stable image from the repository
    ${image} =    Execute Command    redis-cli --raw hget cluster/repository_cache/default data | python3 -c 'import json,sys; m=[m for m in json.load(sys.stdin) if m["id"] == "openldap"][0]; print(m["source"] + ":" + [v["tag"] for v in m["versions"] if not v["testing"]][0])'
    ${output}  ${rc} =    Execute Command    add-module ${image} 1
    ...    return_rc=True
    Should Be Equal As Integers    ${rc}  0
    &{output} =    Evaluate    ${output}
    Set Global Variable    ${ldap_id}    ${output.module_id}
    ${rc} =    Execute Command    api-cli run module/${ldap_id}/configure-module --data '{"provision": "new-domain", "domain": "rwci.test", "admuser": "admin", "admpass": "${USER_PASSWORD}"}'
    ...    return_rc=True  return_stdout=False
    Should Be Equal As Integers    ${rc}  0
    ${rc} =    Execute Command    api-cli run module/${ldap_id}/add-user --data '{"user": "rwci", "display_name": "RW CI", "password": "${USER_PASSWORD}", "locked": false, "groups": []}'
    ...    return_rc=True  return_stdout=False
    Should Be Equal As Integers    ${rc}  0
    ${config} =    Configuration    certificate_password    rwci.test
    Run module action    configure-module    ${config}
    Run module action    add-account    {"name": "rwci"}
    Save profile    rwci
    ${output} =    Execute Command    grep -c '^auth-user-pass' /root/rw-rwci.ovpn
    Should Be Equal    ${output}    1

Check if the right password connects
    ${output} =    Connect client    rwci    rwci '${USER_PASSWORD}'
    Should Contain    ${output}    connected

Check if a wrong password is refused
    ${since} =    Node time
    ${output} =    Connect client    rwci    rwci wrong-password
    Should Contain    ${output}    refused
    # Line read by the CrowdSec collection pserranoa/openvpn: log name, date and address matter
    ${output} =    Execute Command    journalctl --since @${since} -t ovpn-server _UID=$(id -u ${module_id}) -o cat | grep 'wrong password'
    Should Match Regexp    ${output}    (?m)^[0-9-]{10} [0-9:]{8} [0-9.]+:[0-9]+ TLS Auth Error: ovpn-auth: user 'rwci': wrong password

Check if an account is locked while it exists
    ${config} =    Configuration    certificate
    ${error} =    Validation error of    configure-module    ${config}
    Should Be Equal    ${error}    auth_mode_locked

Check if an expired password account is refused, its session token included
    # Before the authenticator: the client answers no code
    Save profile with a short ping    rwci
    # Room for the action and a client start on a slow node: the login must come before the end
    ${end} =    End time in    30
    ${end_seconds} =    Seconds of    ${end}
    Set end date    rwci    ${end}
    # The end date cuts the older session tokens, to the second: a login in that second gets a dead token
    Sleep    2s
    Connect kept client    rwci-ping    rwci '${USER_PASSWORD}'
    ${now} =    Node time
    Should Be True    ${now} < ${end_seconds}    the client connected after the end, give it more time
    Wait Until Keyword Succeeds    60s    1s    Session is closed    rwci
    ${logout} =    Logout time of a session since    rwci    ${now}
    Should Be True    ${end_seconds} - 1 <= ${logout} <= ${end_seconds} + 3    closed at ${logout}, end at ${end_seconds}
    # The client comes back with its session token, then once with its password: both are refused
    Wait Until Keyword Succeeds    60s    2s    Kept client stopped
    History has refused    rwci    account_expired    ${end_seconds}    times=2
    Account is expired    rwci
    Remove kept client
    ${end} =    End time in    86400
    Set end date    rwci    ${end}
    ${output} =    Connect client    rwci    rwci '${USER_PASSWORD}'
    Should Contain    ${output}    connected
    [Teardown]    Remove the end date of rwci

Check if an open older session does not come back with its token
    Save profile with a short ping    rwci
    Save older profile    rwci-ping    rwci-old    ${OLD_GROUPS}
    Connect kept client    rwci-old    rwci '${USER_PASSWORD}'
    Client key agreement is    x25519
    Client connected times    1
    ${since} =    Node time
    ${config} =    Configuration    certificate_password    rwci.test    require_post_quantum=true
    Run module action    configure-module    ${config}
    Wait Until Keyword Succeeds    60s    2s    Session is closed    rwci
    # The restart took the session, and the client asks again with its token: the handshake is refused before the token is read
    Wait Until Keyword Succeeds    90s    3s    Server log has since    no suitable key share    ${since}
    Session is closed    rwci
    Client connected times    1
    # Off again: the same client comes back with its token, no password asked
    ${config} =    Configuration    certificate_password    rwci.test    require_post_quantum=false
    Run module action    configure-module    ${config}
    Wait Until Keyword Succeeds    120s    3s    Client connected times    2
    [Teardown]    Turn the post-quantum switch off and remove the older profiles

Check if the authenticator can be set up
    ${output} =    Run module action    enroll-totp    {"name": "rwci"}
    ${secret} =    Execute Command    echo '${output}' | python3 -c 'import json,sys; print(json.load(sys.stdin)["secret"])'
    ${code} =    Execute Command    python3 -c 'import base64,hashlib,hmac,struct,time; k=base64.b32decode("${secret}" + "=" * (-len("${secret}") % 8)); d=hmac.new(k, struct.pack(">Q", int(time.time()) // 30), hashlib.sha1).digest(); o=d[-1] & 15; print("%06d" % ((struct.unpack(">I", d[o:o+4])[0] & 0x7FFFFFFF) % 1000000))'
    ${error} =    Validation error of    confirm-totp    {"name": "rwci", "code": "000000"}
    Should Be Equal    ${error}    wrong_code
    Run module action    confirm-totp    {"name": "rwci", "code": "${code}"}
    ${output} =    Run module action    list-accounts
    Should Contain    ${output}    "totp_enrolled": true

Check if the login history records the attempts
    ${output} =    Run module action    get-login-history    {"name": "rwci"}
    Should Contain    ${output}    "event": "login"
    Should Contain    ${output}    "reason": "wrong_password"

Check if the login history is limited to a period
    ${events} =    Login events of    rwci
    ${newest} =    Evaluate    max([e["time"] for e in $events])
    ${after} =    Evaluate    $newest + 1
    # An event at from is kept
    ${output} =    Run module action    get-login-history    {"name": "rwci", "from": ${newest}, "to": ${after}}
    ${kept} =    Evaluate    [e["time"] for e in json.loads($output)["events"]]    modules=json
    Should Not Be Empty    ${kept}    the newest event of rwci is not returned with from at its time
    Should Be Equal    ${kept}[0]    ${newest}
    # An event at to is dropped
    ${output} =    Run module action    get-login-history    {"name": "rwci", "from": 0, "to": ${newest}}
    # No $newest in the comprehension: before Python 3.12 Robot cannot see a variable there
    ${dropped} =    Evaluate    [e["time"] for e in json.loads($output)["events"]].count($newest)    modules=json
    Should Be Equal As Integers    ${dropped}    0    an event at to is returned

Check if the login history is encrypted for a public key
    # The node makes the key, so the test needs no key file
    ${key} =    Execute Command    openssl genrsa 2048 2>/dev/null | openssl rsa -pubout -outform DER 2>/dev/null | base64 -w0
    Should Not Be Empty    ${key}
    ${output} =    Run module action    get-login-history    {"name": "rwci", "public_key": "${key}"}
    ${fields} =    Evaluate    sorted(json.loads($output))    modules=json
    Should Be Equal    ${fields}[0]    sealed
    Length Should Be    ${fields}    1
    ${encoding} =    Evaluate    json.loads($output)["sealed"]["encoding"]    modules=json
    Should Be Equal    ${encoding}    gzip
    Should Not Contain    ${output}    rwci

*** Keywords ***
Remove the end date of rwci
    Remove kept client
    Execute Command    rm -f /root/rw-rwci-ping.ovpn
    Execute Command    api-cli run module/${module_id}/set-account-expiry --data '{"name": "rwci", "expires_at": ""}'

Turn the post-quantum switch off and remove the older profiles
    Remove kept client
    ${config} =    Configuration    certificate_password    rwci.test    require_post_quantum=false
    Execute Command    api-cli run module/${module_id}/configure-module --data '${config}'
    Execute Command    rm -f /root/rw-rwci-ping.ovpn /root/rw-rwci-old.ovpn
