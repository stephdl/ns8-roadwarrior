*** Settings ***
Documentation    Screenshots of the module pages
Resource    roadwarrior.resource

*** Test Cases ***
Take screenshots
    [Tags]    ui
    Import Library    Browser
    New Browser    chromium    headless=True
    New Context    ignoreHTTPSErrors=True
    Login to cluster-admin
    Go To    https://${NODE_ADDR}/cluster-admin/#/apps/${module_id}
    Wait For Elements State    iframe >>> h2 >> text="Status"    visible    timeout=10s
    Sleep    5s
    Take Screenshot    filename=${OUTPUT DIR}/browser/screenshot/1._Status.png
    Go To    https://${NODE_ADDR}/cluster-admin/#/apps/${module_id}?page=accounts
    Wait For Elements State    iframe >>> h2 >> text="Accounts"    visible    timeout=10s
    Wait For Elements State    iframe >>> text=Valid until    visible    timeout=10s
    # The column shows only with a hub setting on: 40_backup_restore leaves the full tunnel on
    Wait For Elements State    iframe >>> th >> text="Permissions"    visible    timeout=10s
    Sleep    5s
    Take Screenshot    filename=${OUTPUT DIR}/browser/screenshot/2._Accounts.png
    Go To    https://${NODE_ADDR}/cluster-admin/#/apps/${module_id}?page=sessions
    Wait For Elements State    iframe >>> h2 >> text="Sessions"    visible    timeout=10s
    Sleep    5s
    Take Screenshot    filename=${OUTPUT DIR}/browser/screenshot/3._Sessions.png
    Go To    https://${NODE_ADDR}/cluster-admin/#/apps/${module_id}?page=settings
    Wait For Elements State    iframe >>> h2 >> text="Settings"    visible    timeout=10s
    Wait For Elements State    iframe >>> text="Send all the traffic through the hub"    visible    timeout=10s
    Wait For Elements State    iframe >>> text=Open the local network of the hub to the VPN    visible    timeout=10s
    Wait For Elements State    iframe >>> text=Require post-quantum key exchange    visible    timeout=10s
    Sleep    5s
    Take Screenshot    filename=${OUTPUT DIR}/browser/screenshot/4._Settings.png
    Close Browser
