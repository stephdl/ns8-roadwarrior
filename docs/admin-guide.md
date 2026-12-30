# Admin guide

**English** · [Français](fr/admin-guide.md) · [Español](es/admin-guide.md) · [Italiano](it/admin-guide.md) · [Deutsch](de/admin-guide.md)

This guide is for the NS8 administrator who runs the VPN. The VPN users have their own
[user guide](user-guide.md). The path of the packets, the login and the DNS are explained in
[how the network works](network.md).

The examples use the hub `roadwarrior1` and a second node with `roadwarrior2`.

## Install

The module needs NethServer 8 core 3.26.0 or later. Older cores cannot give the tun device to a
rootless container on Debian 13 (NethServer/ns8-core#1422). It runs on Rocky Linux 9 and
Debian 13.

```sh
add-module ghcr.io/stephdl/roadwarrior:latest 1
```

The output of the command returns the instance name, for example `roadwarrior1`. The module
pulls a second image, `ghcr.io/stephdl/roadwarrior-server`, that runs OpenVPN and dnsmasq. Only
one instance can run on a node.

## A hub and its nodes

```mermaid
flowchart TB
    U["VPN users"] -- "public UDP port<br/>of the hub" --> H
    subgraph N1["node 1"]
        H["roadwarrior1<br/>hub: accounts, PKI,<br/>user server, resolver"]
        S1["spoke of node 1"]
        A1["apps of node 1"]
        H --> S1 --> A1
    end
    subgraph N2["node 2"]
        S2["roadwarrior2<br/>node of the hub"]
        A2["apps of node 2"]
        S2 --> A2
    end
    H -- "link over the cluster VPN" --> S2
```

Each instance is a hub, the default, or a node of a hub. A hub is a VPN of its own, with its
port, network, accounts and login mode. Alone, it serves the apps of its own node. A node of a
hub adds its node to that VPN: it has no users and opens no public port.

A cluster can run one VPN for every node, or separate VPNs: other users, another user domain or
another login mode.

To build a VPN for several nodes:

1. Install one instance per node that runs apps you want to reach.
2. Configure one instance as the hub: host, port, network and login mode. Do this first: a node
   can only join a hub that exists.
3. On each other node, open Settings, choose **Node of a hub** and pick the hub. The node joins it
   in one save.

The **Nodes** page of the hub lists its nodes, what each one shares and the state of their link.
On a node of a hub, the Accounts, Sessions and Nodes pages show a button that opens the same page
on the hub.
From the command line:

```sh
api-cli run module/roadwarrior1/list-spokes
api-cli run module/roadwarrior1/remove-spoke --data '{"module_id": "roadwarrior2"}'
```

To join a node from the command line, carry the request of the node to the hub, then the answer
back:

```sh
csr=$(api-cli run module/roadwarrior2/request-spoke-certificate | jq .csr)
join=$(api-cli run module/roadwarrior1/add-spoke --data "{\"module_id\": \"roadwarrior2\", \"csr\": $csr}")
api-cli run module/roadwarrior2/configure-module --data "{\"mode\": \"spoke\", \"hub\": \"roadwarrior1\", \"expose_samba\": true, \"join\": $join}"
```

`add-spoke` signs only a request made by that instance. A request named after another one fails
with `csr_mismatch`.

## Settings

Fill in the Settings page, or run `configure-module` on the hub:

```sh
api-cli run module/roadwarrior1/configure-module --data - <<EOF
{
  "host": "vpn.example.org",
  "port": 1194,
  "network": "10.8.0.0/24",
  "auth_mode": "certificate_password",
  "user_domain": "ad.example.org",
  "totp_required": false,
  "expose_samba": true,
  "expose_ssh": false
}
EOF
```

`host`, `port`, `network` and `auth_mode` are required on a hub. A node of a hub sends only
`mode`, `hub`, `expose_samba` and `expose_ssh`.

### Fields

- `mode`: `hub` (default) or `spoke`, a node of a hub.
- `hub`: with `spoke`, the instance of the hub this node joins, like `roadwarrior1`.
- `host`: name or address the clients connect to. The first time, the Settings page proposes the
  node FQDN. Prefer a name of its own, like `vpn.example.org`: see [DNS](#dns).
- `port`: UDP port, from 1024 to 65535. It must be free on the node. Forward it on your router,
  toward the node.
- `network`: private IPv4 network from /16 to /28, like `10.8.0.0/24`. The hub also takes the
  network next to it to link the nodes, `10.8.1.0/24` here. That pair must not overlap the cluster
  network or a network of the node, and both halves must be private.
- `auth_mode`: `certificate`, or `certificate_password` to also check the password of the user
  domain.
- `user_domain`: the user domain, required with `certificate_password`.
- `totp_required`: refuse the accounts without an authenticator. Needs `certificate_password`.
- `expose_samba`: open the ports of the Samba domain controller of the node, and push a route to
  it. See [A domain controller on the hub node](#a-domain-controller-on-the-hub-node).
- `expose_ssh`: accept SSH from the VPN users, on the ports where sshd answers.
- `full_tunnel`: on a hub only, send all the traffic of the users through the hub to the Internet.
  The Settings page calls it **Send all the traffic through the hub**. A request without it keeps
  the saved value. See [All the traffic through the hub](#all-the-traffic-through-the-hub).
- `require_post_quantum`: on a hub only, accept only the VPN apps that offer the post-quantum key
  exchange. Off by default. The Settings page calls it **Require post-quantum key exchange**, in
  the section **Connection security**. A request without it keeps the saved value. See
  [Require the post-quantum key exchange](#require-the-post-quantum-key-exchange).
- `lan_access`: on a hub only, open the networks of `lan_networks` to the users. `false` closes
  them and keeps the list. `true` needs a list, sent or saved. A request without it keeps the
  saved value. The Settings page calls it **Open the local network of the hub to the VPN**. See
  [Networks behind the hub](#networks-behind-the-hub).
- `lan_networks`: on a hub only, the private networks behind the hub node that the users reach,
  like `["192.168.1.0/24"]`. A single address is saved as a /32. Empty by default. A request
  without it keeps the saved list. The Settings page calls it **Networks or addresses to open**.

A request without a field: `full_tunnel`, `require_post_quantum`, `lan_access` and `lan_networks` keep
their saved value.
`totp_required`, `expose_samba` and `expose_ssh` become false. `user_domain` is required with
`certificate_password`: without it the request fails with `user_domain_required`.

What the VPN users reach on a node:

| Port | Open |
| --- | --- |
| 80/tcp, 443/tcp | always, Traefik |
| 53/tcp, 53/udp | always, the resolver |
| Samba ports, NTP 123/udp | with `expose_samba` |
| SSH | with `expose_ssh`, else rejected |

The SSH port is the one where sshd answers among the ports the node firewall opens. The module
checks it at each save: after you move sshd, save the settings again.

### Require the post-quantum key exchange

By default the users connect with the best key exchange their app knows. A recent app uses
`X25519MLKEM768`, which a future quantum computer cannot break. An older app uses `X25519`, and
the traffic it records today could be read later.

Turn on **Require post-quantum key exchange**, in the section **Connection security** of the
Settings page. The user server then refuses two kinds of client: an app that does not offer
`X25519MLKEM768`, and an app limited to TLS 1.2. Apps built with OpenSSL older than 3.5 are in
this case, for example the ones of Debian 12 or Ubuntu 24.04. The refused app shows no useful
reason, at most `TLS handshake failed`. Tell the users before you turn it on.

The change restarts the hub. Every session and the link of the nodes drop once, then come back.
An older app cannot come back. The users keep their profile: do not send a new one. A save that
does not change the switch restarts nothing. Turning it off lets every app connect again.

Before you turn it on, list the connections that would be cut. Run this command on the hub node:

```sh
journalctl -t ovpn-server -g "key agreement" | grep -v "key agreement: X25519MLKEM768"
```

The refused clients are not in its output, because they never finish the handshake. Look for them
after the change, in the same journal:

```sh
journalctl -t ovpn-server -g "no suitable key share|no shared cipher"
```

`no suitable key share` is an app limited to X25519. `no shared cipher` is an app limited to
TLS 1.2. The link of the nodes always requires the post-quantum exchange, with or without this
switch.

### A domain controller on the hub node

A domain controller can run on the same node as the hub, even on the main address of the node.
With `expose_samba` on, the users reach it through the VPN, and it sees their VPN address.

- A domain controller on an address of the main card of the node, the main address or a second
  one: on that address only the Samba ports and ping are open. SSH, cluster-admin on 80 and 443,
  9090 and 9100 stay closed, even with `expose_ssh` on.
- A domain controller on another card of the node, or on another node: its address opens what the
  table above lists for a node. 80 and 443 are open, cluster-admin included, and SSH with
  `expose_ssh` on. 9090 and 9100 stay closed. This is as before.
- A user at the office, on a private network, gets no route to the domain controller when it is
  also the address of the server. The computer reaches it directly over the LAN. The realm still
  resolves through the VPN.
- If the router of the office hides the source of the connections it forwards from the Internet
  to the hub, every user looks like an office user. The users outside then do not reach this
  domain controller.
- After you add a domain controller, or change its address, save the settings of the hub again.

### All the traffic through the hub

With `full_tunnel` on, the users reach the Internet through the hub. Their traffic leaves with
the public address of the hub node. Keep in mind:

- A change of this setting closes every VPN session once. Change it when nobody is connected.
  - The `openvpn` command reconnects by itself, except on a Linux system with IPv6 turned off: it
    stops with `Linux can't add IPv6 to interface tun0` until the user adds the option of the
    [user guide](user-guide.md).
  - NetworkManager reconnects without its tunnel routes. It still shows as connected, and all the
    traffic leaves outside the VPN until the user turns the VPN off and on.
  - The same is expected at the update to this version, on a hub that already has the setting
    on. Not tested.
- No port is filtered toward the Internet. Spam or an attack from an infected laptop leaves with
  the address of your node.
- The users reach the nodes as before. The LAN behind the hub node stays closed, unless you turn on
  `lan_access` with its networks in `lan_networks`.
- The clients refuse IPv6: an IPv6 only site does not open, a site with both opens over IPv4.
- The DNS queries go to the hub resolver. Windows clients also get `block-outside-dns`. The
  `openvpn` command on Linux needs one more option, given in the user guide.
- Not tested: Windows, macOS, phones. NetworkManager, IPv6 included, was not tested on a real
  desktop.

When you turn it on or off, tell the users:

- Download a new profile. With the setting on, it holds `preresolve`, so the client comes back by
  itself after a long outage. With it off, the client follows the hub if its address changes.
- With NetworkManager, remove `never-default` when it is on, set it again when it is off. Else
  the traffic leaves outside the VPN, or the Internet is lost. The user guide gives the commands.
- With NetworkManager, turn the VPN off and on after the change.

The Settings page shows an error when the exit is on but its rules could not load.
`get-configuration` then returns `exit_state` `closed`: the users reach the nodes, not the
Internet. Read the logs of the module, then save the settings again or turn the option off. The
values are `off`, `open`, `closed` and `unknown`, see [How the network
works](network.md#all-the-traffic-through-the-hub).

### Networks behind the hub

Turn on `lan_access` and list in `lan_networks` the networks of the hub node that the users may
reach, like a printer or a NAS. It works with `full_tunnel` on or off, and on a second network
card of the node. For the Internet exit alone, leave the access off.

With the access off, the hub works as with an empty list: no route, no rule. The list is kept,
and comes back when the access is turned on again. The access is on only with a list: `true`
with an empty list, or with none saved, fails with `lan_networks_required`.

A request without `lan_access` keeps the saved value. It never opens an access that was turned
off, even when it sends a list: the list is saved, and stays closed. Send `lan_access: true` to
open it. A request with `lan_networks: []` and no `lan_access` closes the LAN, as before. Before
this setting, a hub with a list was open: after the update it is on, and a hub without a list is
off. Nothing needs to be done.

Under the list, the Settings page shows a button for each private network of the cards of the
hub node, when the list does not hold it yet. A click adds it to the list. Nothing is saved until
you save. On a rented server, this network can belong to the provider and to other customers:
add it only if your own devices are on it. A node in a container has no card of its own, so it
gets no button: type the network.

To go back to an older version of the module, empty the list first. An older version does not
know the access setting, so it opens a kept list.

- The devices see the address of the hub node, not the VPN address of the user. They cannot tell
  the users apart.
- The hub node and every node of this hub stay closed through the LAN, on every port. The users
  still reach them through the VPN, as before. An address added to a node later is refused only
  after the VPN unit of that node restarts, or after the node or the hub is saved.
- A cluster node that is not a node of this hub is reached like any computer of the LAN, SSH
  included. Make it a node of this hub, or leave its network out of the list.
- The router of a listed network is reachable too, with its admin page.
- List the smallest networks you need, down to one address.
- A user whose home network uses the same addresses as a listed network reaches only one of them.
  Prefer an office network that homes rarely use, not `192.168.0.0/24` or `192.168.1.0/24`.
- A user at the office, on a listed network, gets no route to that network: the computer reaches
  it directly. The same goes for a user in another private network of the office when the server
  address is in a listed network. The logs of the module name the account and the route left
  out.
- If the router of the office hides the source of the connections it forwards from the Internet
  to the hub, every user looks like an office user and gets no route to that network.
- A LAN name works only when the hub node resolves it. With `full_tunnel` off, the users send to
  the hub only the domains of the apps: a LAN name under the parent domain of the node works, a
  name like `printer.lan` does not. Use the IP address. With `full_tunnel` on, every name the
  node resolves works.

A change of the list keeps the users connected. A removed network is closed at once, open
connections included: the hub accepts a reply only from a network that is open now, so a
device that keeps sending, like a camera, stops reaching the users too. A new network comes at the next connection of each user. Tell the
NetworkManager users to turn the VPN off and on after a change: else they lose their VPN routes
at the next automatic reconnect, and their traffic leaves outside the VPN. The `openvpn` command
needs nothing.

A save fails when the hub cannot reload its rules. The old rules may then still be loaded, so a
removed network may still be open. The log says what is loaded when the hub can read it, and
`lan_state` and `exit_state` show it: `open` with the access off or an empty list, or with
`full_tunnel` off, means that the old rules still accept it. Read the logs of the module, then save again.

Before you fill the list, update the instance of every node of this hub. A node publishes the
addresses of its machine, so the hub can refuse them. While one node has not published them, the
LAN stays closed for everybody. The Internet exit and the nodes stay open.

A node sends its addresses to the leader node. While the leader is off, a node that gets a new
address keeps the old one known by the hub, so its new address answers through the LAN. After
an outage of the leader, if a node changed its address meanwhile, save the settings of the hub.

`get-configuration` returns `lan_access`, true when the access is on and the list is not empty.
`lan_networks` is the saved list, also when the access is off: it alone does not say that the
LAN is open. Read `lan_access`, or `lan_state` for the loaded rules. `node_networks` gives the
networks of the buttons.

`lan_state` is read from the loaded rules:

- `off`: the access is off or the list is empty, and no rule accepts a network, or the instance
  is a node of a hub. With the access off, the nodes that did not publish their addresses do not
  count.
- `open`: the rules accept the listed networks. With the access off or an empty list, a failed
  save left the old rules loaded: save again.
- `closed`: the hub could not load its rules, or a node of `lan_blocked_by` did not publish its
  addresses. The users reach the nodes, not the LAN. Read the logs of the module. For each node
  that is named, update its instance, or remove it from the hub if it left. Then save the
  settings of the hub again.
- `unknown`: the server is stopped, or its rules are not loaded yet.

### Locked settings

While accounts exist, `host`, `port`, `network` and `auth_mode` cannot change. Host, port and
login prompt are written in every profile already sent, and the network in the HTTP route
allowlists. Remove all the accounts to change them.

### Validation errors

| Error | Means |
| --- | --- |
| `invalid_network` | not a network address |
| `network_not_allowed` | not private IPv4, or outside /16 to /28 |
| `network_overlap` | the network or its link half overlaps the cluster network or a node network |
| `link_not_private` | the link half is public, as with `192.168.0.0/16` |
| `port_in_use` | another service uses the UDP port |
| `host_locked`, `port_locked`, `network_locked`, `auth_mode_locked` | accounts exist |
| `user_domain_required`, `user_domain_not_found` | password mode without a valid domain |
| `totp_needs_password` | `totp_required` in certificate mode |
| `hub_not_found` | the hub does not exist |
| `not_joined` | send the answer of `add-spoke` as `join` |
| `link_overlap` | the link network of the hub overlaps a network of this node |
| `accounts_exist` | a node of a hub has no users: remove them first |
| `hub_has_spokes` | remove the other nodes before leaving the hub role or changing the network |
| `lan_networks_required` | `lan_access` is true with an empty list, or with none sent and none saved |
| `invalid_lan_network` | an entry of `lan_networks` is not an IPv4 network or address, or has host bits, like `192.168.1.5/24` |
| `lan_network_not_private` | an entry of `lan_networks` is outside `10.0.0.0/8`, `172.16.0.0/12` and `192.168.0.0/16` |
| `lan_network_overlap` | an entry of `lan_networks` overlaps the VPN network, its link half or the cluster network |
| `too_many_lan_networks` | more than 20 entries in `lan_networks` |

The errors of `lan_networks` give the bad entry as their value. The overlap is checked only when
the access ends up on: a kept list may overlap a new VPN or cluster network while the access is
off, and turning it on checks it again. A restore checks the saved list against the cluster too
when the access is on: with an overlap, the hub stays stopped until you fix the list.

Saving keeps the users connected when only the resolver or the routes change, for example
`expose_samba`. A change of the server settings restarts it and drops the sessions.

## Keep an app for the VPN users

To close a web app to the Internet and keep it for the VPN users, paste the VPN network, for
example `10.8.0.0/24`, in **Allow access from** of the HTTP route of the app. Traefik then
answers 403 to everyone else. This works on every node of the hub: the node sees the VPN address
of the user.

## Accounts

```mermaid
stateDiagram-v2
    [*] --> Enabled: add-account
    Enabled --> Disabled: disable-account
    Disabled --> Enabled: enable-account
    Enabled --> Expired: end date reached
    Expired --> Enabled: set-account-expiry, later date or none
    Enabled --> Enabled: renew-account
    Enabled --> [*]: remove-account
    Disabled --> [*]: remove-account
```

```sh
api-cli run module/roadwarrior1/add-account --data '{"name": "john"}'
api-cli run module/roadwarrior1/list-accounts
api-cli run module/roadwarrior1/remove-account --data '{"name": "john"}'
```

Names match `^[A-Za-z0-9][A-Za-z0-9._-]{0,63}$`, and `server` is reserved. In password mode, use
the user name of the user domain: the login must match the certificate name.

`list-accounts` returns, for each account, the certificate status, the authenticator status, the
session state, the disabled flag, the creation and the last login time. It also returns
`expires_at`, empty without an end date, and `expired`, true once the hub node has passed it.
`allow_internet` and `allow_lan` are the saved rights of the account, see below.

- `remove-account` revokes the certificate and closes the session.
- `disable-account` closes the session and refuses every new one, in every login mode. The
  certificate stays valid, so `enable-account` gives the access back with the same profile. A
  disabled account cannot get, confirm or reset an authenticator, nor renew its certificate.
- `renew-account` revokes the certificate, issues a new one and closes the session. The
  authenticator and the login history stay. The profile already sent stops working, so send the
  new one. Use it when a laptop is lost but the account must stay.
- `kill-session` closes the open session and tells the client to stop instead of reconnecting.
  The session token stops working too, so the user types the password and the code again. It
  returns `no_session` if the account is not connected.

When the open session cannot be closed, these four actions fail, so you know it may still be open.
`disable-account` and `renew-account` have saved their change: run `kill-session` to retry.
`remove-account` has revoked the certificate but keeps the account: run it again.

Certificates and the revocation list last 10 years, the CA 20 years. The Status page warns 90 days
before the CA expires.

### End date

An account can have an end date. From that moment the account is refused in every login mode, like
a disabled account. Without a date there is no limit, and older accounts have none.

```sh
api-cli run module/roadwarrior1/add-account --data '{"name": "john", "expires_at": "2027-01-01T00:00:00Z"}'
api-cli run module/roadwarrior1/set-account-expiry --data '{"name": "john", "expires_at": "2027-07-01T00:00:00Z"}'
api-cli run module/roadwarrior1/set-account-expiry --data '{"name": "john", "expires_at": ""}'
```

- `expires_at` is the first moment of refusal, in UTC. At that second the login is refused. The
  server reads the clock of the hub node.
- The Accounts page asks for the last day of access, in the time zone of the browser. It sends the
  midnight that ends that day.
- `set-account-expiry` needs both fields. An empty `expires_at` removes the date. A missing
  `expires_at` is an error and changes nothing.
- A value that is not a date like the one above is refused with `invalid_expires_at`. A date now or
  in the past is refused with `expires_at_past`. Sending the date already saved does nothing, even
  a past one.
- An expired account keeps its certificate and its profile. A later date, or no date, lets the same
  profile connect again. You can still enable, renew, enroll or download an expired account first.
- `enable-account` does not change the date. A disabled and expired account is refused as
  disabled.

What happens to an open session:

- At the end date the server closes the session. The client notices about one minute later, tries
  again and is refused. During that minute it looks connected, but nothing passes.
- A sooner date, or a first date, closes the open session at once, like `disable-account`. The user
  connects again by hand and gets the new limit. In password mode the user types the password
  again.
- A later date, or no date, keeps the session. It still closes at the old date, then the client
  comes back alone within about one minute.
- If the open session cannot be closed, `set-account-expiry` fails and its log says so. The date is
  saved, but the session may stay open. Send the same date again: it tries to close the session
  once more. Without such a failure, the same date again does nothing.
- An end date the server cannot read refuses the account, with `error` in the login history. This
  happens if `expires_at` was changed by hand in `accounts.json`, and then `list-accounts` shows
  the account as expired. Set a new date with `set-account-expiry`.

### Internet and local network per account

Each account has two rights. `allow_internet` lets it go to the Internet through the hub.
`allow_lan` lets it reach the networks behind the hub. Both are on for a new account, and for
every account made before these rights.

```sh
api-cli run module/roadwarrior1/add-account --data '{"name": "john", "allow_internet": false}'
api-cli run module/roadwarrior1/set-account-rights --data '{"name": "john", "allow_internet": true, "allow_lan": false}'
```

- `add-account` takes both fields as an option. A missing field gives the right.
- `set-account-rights` needs the three fields. A missing field is an error and changes nothing.
  An unknown account fails with `account_not_found`.
- The settings of the hub stay the main switches. A right gives nothing while `full_tunnel` or
  `lan_access` is off. The right is kept, and works when the setting is turned on again.
- `list-accounts` returns the saved rights, whatever the settings of the hub.
- A value other than `true` or `false`, written by hand in `accounts.json`, gives no right. The
  module logs it. `set-account-rights` writes a clean value again.

What a change does to an open session:

- A removed right closes the access at once, and closes the session of that account. The other
  users stay connected. The user connects again by hand. In password mode the user types the
  password again. This also happens when the setting of the hub is off.
- A given right keeps the session. It works at the next connection: the user turns the VPN off
  and on.
- If the session cannot be closed, `set-account-rights` fails and its log says so. The rights are
  saved. Send the same values again: it closes the session this time, if the account still lacks
  the right. Without such a failure, the same values again close nobody. They also write the
  rights for the server again.
- It works with the server stopped or still starting too: no session is open then.

What the rights do not cover:

- Every account still reaches the web apps of the nodes, a shared Samba DC on its ports, and SSH
  of a node that opens it.
- The resolver of the hub still answers every name, also to an account without the Internet
  right. A DNS tunnel stays possible.
- An account without the Internet right keeps its own Internet connection. A `redirect-gateway`
  added to its profile gets nothing out through the hub.
- With NetworkManager, that user has no Internet at all until the VPN connection is limited to its
  own networks, as on a hub with `full_tunnel` off. Nothing leaks. The
  [user guide](user-guide.md#linux-with-networkmanager) gives the option.

If the hub cannot read or apply the rights at a login, the account reaches the nodes only, and the
log of the server says why. If the hub cannot tell whether the VPN address still holds a right of
its last user, it refuses the login with `error` in the login history.

The rights are in `accounts.json`, so the backup, a restore, a clone and a move keep them. A
downgrade to a version without them gives both rights back to every account.

### Profile

On the Accounts page, **Download profile** gives `NAME@HOST.ovpn`. **Download ZIP archive** gives a
zip with the same profile, the keys as separate files (`ca.crt`, `NAME.crt`, `NAME.key`,
`tls-crypt.key`) and a second profile, `NAME@HOST-separate-files.ovpn`, that points to them. Use
the archive for a client that asks for each file apart, like the GNOME network settings.

The profile holds the CA, the client certificate and key, and the tls-crypt key. Routes and DNS
settings are not in it: the server pushes them at each connection. In password mode it asks for
the user name and the password. The authenticator code is not in the profile: the server asks it
when the account has one, so the profile keeps working when an authenticator is set up later.

In certificate mode the profile alone gives access. Send it through a safe channel. Give the user
the [user guide](user-guide.md) with it.

From the command line:

```sh
api-cli run module/roadwarrior1/download-client-config --data '{"name": "john"}'
```

`download-client-config` and `enroll-totp` encrypt their output for the browser that sends a
`public_key`, as the UI does. The core keeps task output in Redis for some hours, and only
ciphertext lands there. Without `public_key`, the output is in plain text and Redis replicates it
to every node, with the client key or the TOTP secret. Use that form only to troubleshoot.

## Authenticator (TOTP)

In password mode, an account can also ask for a 6 digit code from an authenticator app.

1. On the Accounts page, choose **Set up authenticator** for the account, with the user next to
   you or on a call.
2. The user scans the QR code with an app like FreeOTP, Aegis or Google Authenticator, or types
   the secret.
3. Type the code the app shows. The authenticator is active once the code is accepted.

The secret is shown once. A new setup replaces it, and the previous secret stays active until the
new one is confirmed. **Remove authenticator** removes it: the user then logs in with the password
only, or cannot log in at all when `totp_required` is on.

```sh
api-cli run module/roadwarrior1/enroll-totp --data '{"name": "john"}'
api-cli run module/roadwarrior1/confirm-totp --data '{"name": "john", "code": "123456"}'
api-cli run module/roadwarrior1/reset-totp --data '{"name": "john"}'
```

Codes use SHA-1, 6 digits and 30 second steps, with one step of tolerance on each side. A code
works once. It is spent only when the password is right.

```mermaid
sequenceDiagram
    participant C as Client
    participant S as OpenVPN server
    participant L as User domain
    C->>S: certificate, user name, password
    S->>L: check the password
    L-->>S: ok
    S-->>C: challenge "Authenticator code"
    C->>S: 6 digit code
    S-->>C: connected, session token for 12 hours
```

The challenge lasts 3 minutes and works once: a wrong code sends the user back to the password.
The session token covers renegotiations and short reconnects for 12 hours, so the user is not
asked again.

## Login history

The Accounts page shows the history of each account with a date filter, and downloads it as JSON,
per account or for every account.

```sh
api-cli run module/roadwarrior1/get-login-history --data '{"name": "john"}'
api-cli run module/roadwarrior1/get-login-history --data '{}'
```

Three optional fields narrow and protect the result:

- `from`: first second of the period, in seconds since 1970. An event at this time is returned.
- `to`: end of the period, in seconds since 1970. An event at this time is not returned.
- `public_key`: base64 SPKI RSA-OAEP key. The output is then only `sealed`, with `encoding` set
  to `gzip`: the history is gzipped, then encrypted. No name or address is readable in it.

```sh
api-cli run module/roadwarrior1/get-login-history --data '{"name": "john", "from": 1767225600, "to": 1769904000}'
```

It returns the logins, the logouts and the refused attempts, newest first. A logout holds the
session duration and the traffic. A refusal holds a reason: `wrong_password`, `wrong_code`,
`challenge_expired`, `code_reused`, `account_disabled`, `account_expired`, `totp_not_enrolled`,
`certificate_mismatch` or `error`.

These errors end the action: `invalid_period` when `from` is not below `to`, `invalid_public_key`
for a key that is not an RSA key of 2048 bits or more, `server_not_running` with a key while the
server is stopped, and `history_too_large` when the sealed result is above 7.5 MB of gzip. Nothing
is cut silently: choose a shorter period. A failed read of the history also fails the action.
Without a key, a stopped server gives an empty list.

Without `public_key`, the plain history stays in Redis for hours, so use it only to troubleshoot
as root.

The history keeps one year of events. A busy instance keeps less: when the file passes 32 MB, only
the last 100000 events stay.

The **Download login history** button of the Accounts page opens a window to choose the period. It
starts with the last 30 days, today included, and nothing downloads until you click **Download
JSON**. Both days are included in full, in the time zone of the browser. Clear a date to leave that
side open. With both dates empty, you get everything the server keeps: one year at most, and less
on a busy server. If the result is too large, the window shows a message next to the dates: choose
a shorter period and try again. The download is encrypted in the same way, and the JSON file does
not change. The window of one account has its own date filter and does not change.

### Ban the addresses that guess passwords

CrowdSec can read the refused logins of the hub. On the node of the hub, install the CrowdSec
module and enable the collection `pserranoa/openvpn`. It bans an IPv4 address after a few refusals
in a short time.

Only a wrong password, a wrong code and a certificate of another user count. A disabled or expired
account does not. To see these lines:

```sh
journalctl -t ovpn-server -g "TLS Auth Error: ovpn-auth"
```

The collection also counts the packets sent without the key of the server, `tls-crypt unwrapping
failed`. Their source address can be forged, so add your fixed addresses to the CrowdSec
allowlist. The users behind one public address share the same ban.

## Sessions

The **Sessions** page lists the open sessions, refreshes every 30 seconds and can disconnect one.
`get-vpn-status` returns whether the server runs, the open sessions and the CA expiry date.

## DNS

The hub runs a resolver on the first address of the VPN network, for example `10.8.0.1`. It
answers the host names of the HTTP routes of every node of the hub with the address of that node
in the VPN. It forwards the Samba realm of each shared domain controller to that controller.
Other names go to the resolver of the hub node.

The host of the VPN server is never answered through the VPN, so a client can always reconnect,
unless `full_tunnel` is on: the client then asks every name through the VPN. A profile made with
`full_tunnel` on resolves the host before it connects, so it does not need the VPN resolver to come
back.
Use a dedicated name for it, like `vpn.example.org`. If it is the FQDN of the node, cluster-admin
on that name stays outside the tunnel.

Split DNS needs an OpenVPN 2.6 or newer client. The server runs OpenVPN 2.7. Older clients still
connect but may not use the VPN resolver.

## Keep cluster-admin for the VPN

cluster-admin runs on the leader node. Through the VPN it answers on the link address of that
node, for example `https://10.8.1.2/cluster-admin/` with the network `10.8.0.0/24`. The Settings
page of the hub shows this URL while the link of the leader is up. It warns instead when the
leader is not a node of the hub or its link is down. The Nodes page and `list-spokes` give the
address of every node: the leader is the one with `"leader": true`.

To keep cluster-admin for the VPN users, paste the VPN network in **Allow access from** of the
`cluster-admin` HTTP route. The browser warns about the certificate on that URL: it is not made
for an IP address.

When the VPN is down, cluster-admin then answers 403 to everyone. Keep SSH access to the leader.
To open it again, read the route, empty its list of allowed addresses, and write it back:

```sh
api-cli run module/traefik1/get-route --data '{"instance": "cluster-admin"}' |
  jq '.ip_allowlist = []' |
  api-cli run module/traefik1/set-route --data -
```

Replace `traefik1`, twice, with the Traefik instance of the leader.

## Windows computers in the domain

With `expose_samba` on, the VPN opens the ports of the domain controller, NTP included, and the
realm resolves through the tunnel.

A computer already joined to the domain opens the session with its cached credentials, then the
user connects the VPN. Kerberos, the shares and the group policies work from there.

A network logon before the session, for a new user or an expired password, needs the VPN up
before Windows asks for the password. Only the `certificate` mode allows it, with the profile
started by the OpenVPN service. Joining a computer to the domain through the VPN is not tested.

## Backup, restore, clone and move

The backup holds the settings, the PKI with the revocation list, the accounts with their end
date and their rights, the authenticator secrets, the used codes, the login history and the VPN address of each
account. A node of a hub also keeps its link key and certificate. The access to the networks
behind the hub and its list are kept, on or off.

A restore, a clone or a move runs `configure-module` again with the saved settings. It creates
the tun, the firewall zone and, for a hub, the public port on the target node. The CA is the same,
so the profiles already sent stay valid. They point to the old host until the host name points to
the new node.

On the same node as the original instance, the copy cannot take the same port and network. It
stays stopped and logs the conflict. When the original is removed, the copy starts on its own: a
restore or a move with "replace" ends that way. After a plain clone, remove the original or change
the settings of the copy.

A clone of a node of a hub does not reuse the join of its original: join it again. A node
restored before its hub stays stopped and starts when the hub is configured.

## Uninstall

```sh
remove-module --no-preserve roadwarrior1
```

The profiles of the users of a hub stop working.

## Troubleshooting

A user cannot connect:

- Check that the UDP port is forwarded to the node, and that `host` resolves to the public address.
- Read the refusal reason in the login history of the account.
- Read the logs of the module in the NS8 interface.

A user connects but cannot open an app:

- Follow the checks of the [user guide](user-guide.md#check-the-connection).
- On Linux with NetworkManager, check that the connection uses the VPN only for its own networks
  when `full_tunnel` is off, and for all the traffic when it is on.
- Check that the app route allows the VPN network, or allows everyone.

A user stays connected after a change of `full_tunnel`, the web works but the company apps do not:
on Linux with NetworkManager, the VPN lost its routes, and the traffic leaves outside the VPN. Turn
it off and on. A restart of the hub does the same only if the account gets another VPN address,
which is rare: see [Stable VPN addresses](network.md#stable-vpn-addresses).

A user stays connected after a long outage of the hub, and nothing works, not even the web: on
Linux with NetworkManager and a host name in the profile, the VPN is stuck. Turn it off and on.

A Linux user of the `openvpn` command cannot connect after `full_tunnel` was turned on, with
`Linux can't add IPv6 to interface tun0`: IPv6 is turned off on that system. The user adds the
option of the [user guide](user-guide.md#linux-with-the-openvpn-command).

A user cannot connect after **Require post-quantum key exchange** was turned on, with
`TLS handshake failed` in the app: the app may be too old, or the network may block the VPN. The
journal of the hub holds `no suitable key share` or `no shared cipher` for an app that is too old.
Then the user updates the app, or you turn the switch off. Without these lines, look at the
network and at the server first. See [Require the post-quantum key exchange](#require-the-post-quantum-key-exchange).

A node shows its link down on the Nodes page: check that the hub runs and that the cluster VPN
between both nodes works.

cluster-admin answers 403: its route allows only the VPN network, and you are outside the VPN or
the VPN is down. Connect the VPN, or open the route again from SSH on the leader with the command
of [Keep cluster-admin for the VPN](#keep-cluster-admin-for-the-vpn).
