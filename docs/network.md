# How the network works

**English** · [Français](fr/network.md) · [Español](es/network.md) · [Italiano](it/network.md) · [Deutsch](de/network.md)

This page explains the path of a VPN client, from the Internet to the web apps of the node, and to the other nodes of the cluster.

An instance is a hub, the default, or a node of a hub, a spoke. A hub with no node serves the apps of its own node. See [A hub and its nodes](#a-hub-and-its-nodes) for the other nodes.

## The pieces

```mermaid
flowchart LR
    client["VPN client<br/>laptop or phone<br/>gets 10.8.0.x"]

    subgraph node["NS8 node"]
        direction TB
        nic["public interface<br/>UDP port of the instance"]

        subgraph module["roadwarrior instance, rootless"]
            subgraph pod["hub pod, private network namespace"]
                ovpn["user server<br/>tunrw 10.8.0.1/24"]
                s2s["link server<br/>tuns2s 10.8.1.1/24"]
                dns["resolver on 10.8.0.1"]
            end
            spoke["spoke container<br/>host network"]
        end

        tun["tun device tunrwN<br/>10.8.1.2/23<br/>created by the core"]
        zone["firewalld zone tunrwN<br/>443, 80, 53, Samba ports<br/>SSH rejected or open"]
        traefik["Traefik<br/>HTTP routes"]
        apps["web apps of the node"]
        samba["Samba DC of the node<br/>optional"]
        ldap["user domain<br/>through ldapproxy"]
    end

    client -- "encrypted UDP" --> nic --> ovpn
    ovpn --> s2s -- "cluster VPN" --> spoke
    spoke -- "decrypted packets" --> tun
    tun --> zone
    zone --> traefik --> apps
    zone --> samba
    ovpn -. "password check" .-> ldap
```

The module runs rootless, so it cannot create network devices or firewall rules on the node. It asks the core instead:

- `add_tun` creates the tun device of the spoke with its address on the link, for example `10.8.1.2/23`.
- `add_custom_zone` puts the tun in its own firewalld zone. That zone opens only the ports the clients need.
- `add_public_service` opens the UDP port of the instance on the public side.

The user server, the link server and the resolver run in a private network namespace, owned by the module. There they create their own tun devices and forward between them. The spoke runs with the host network and receives its tun from the core. It does not configure addresses or routes itself (`ifconfig-noexec`, `route-noexec`).

## A login

```mermaid
sequenceDiagram
    participant C as VPN client
    participant O as OpenVPN
    participant A as ovpn-auth
    participant L as user domain
    participant H as login history

    C->>O: TLS handshake with the client certificate
    O->>O: check CA and revocation list
    C->>O: user name, password
    O->>A: check in a child process
    A->>A: user name must equal the certificate name
    A->>A: refuse a disabled or expired account
    A->>L: bind with the user password
    L-->>A: ok or refused
    alt account with an authenticator
        A-->>O: AUTH_FAILED with a CRV1 challenge
        O-->>C: ask for the authenticator code
        C->>O: reconnect with CRV1, state id and code
        O->>A: check the challenge state and the TOTP code
    end
    A-->>O: result through auth_control_file
    A->>H: refused, with the reason
    O->>O: ovpn-connect refuses a disabled or expired account and sets session-timeout
    O->>O: ovpn-connect puts the VPN address in the sets of the account rights
    O->>H: login, with addresses
    O-->>C: VPN address, routes, DNS settings
    Note over C,O: Later renegotiations use a session token valid for 12 hours, until an admin disconnects the account or it expires
```

In certificate mode the password and code steps are skipped: the certificate alone gives access.

The challenge state lives 3 minutes and works once.

`ovpn-connect` runs at each new session, in both modes. For an account with an end date it writes
`session-timeout` in the options of the session on the server: the seconds left, at most
2147483647. The server closes the session at the end. A value of 0 or less, or above that cap,
would open the session with no limit, so an account with no time left is refused instead.

`session-timeout` is not pushed to the client. The number changes at each login, and a client that
pulls changed options closes and reopens its tun when it reconnects: NetworkManager then loses its
routes. So the client learns of the end only when its ping times out, about one minute later. It
tries again and is refused.

The session token is checked against the end date too: a reconnect or a renegotiation after the
end is refused, with `account_expired` in the login history.

The end dates are in `/run/ovpn/expiry.json`. A missing file means no date. A file the server
cannot read, or a value that is not a whole number for this account, refuses the login with
`error`: a fault must not let an expired account in with no limit. The other accounts are not
touched by a bad value.

### The key exchange

The user tunnel takes the best key exchange both sides know. With a recent client it is `X25519MLKEM768`. An older client uses `X25519`, or TLS 1.2. With **Require post-quantum key exchange** on, the user server gets `tls-groups X25519MLKEM768`. A client without it fails the handshake: `no suitable key share` for X25519, `no shared cipher` for TLS 1.2. With the switch off, the line is not there and the file is the same as before the option existed. The link between the nodes always has this line, so it does not depend on the switch.

## Where the packets can go

```mermaid
flowchart LR
    client["VPN client 10.8.0.2"]

    subgraph node1["node 1, runs the hub"]
        pod["hub pod<br/>nft forward"]
        tun1["tunrwN 10.8.1.2"]
        svc["Traefik, Samba"]
        ssh1["SSH"]
    end

    node2["node 2, joined the hub"]
    node3["node 3, no spoke"]
    lan["LAN"]
    internet["Internet"]

    client --> pod
    pod -- "link" --> tun1
    tun1 -- "allowed by the zone" --> svc
    tun1 -. "rejected unless opened" .-> ssh1
    pod -- "link" --> node2
    pod -. "no link" .-> node3
    tun1 -. "no forward" .-> lan
    pod -. "with lan_access" .-> lan
    pod -. "with full_tunnel" .-> internet
```

The node does not forward packets from the tun zone. So a client reaches the services of the nodes that joined the hub, and nothing else, unless `full_tunnel` is on or `lan_access` is on with a network in `lan_networks`. The default route of the client stays on its own network: its Internet traffic does not enter the VPN, unless `full_tunnel` is on.

The zone of the node never forwards, and a rootless module cannot add a firewalld policy. So the Internet and the LAN are reached from the hub pod: it masquerades the users behind the address of the hub node, without firewalld. The Internet needs `full_tunnel` on, the LAN `lan_access` on with a network in `lan_networks`.

The exit refuses the addresses of the hub node, read at each start, each save and each event: an address added later is refused only from then on, and a save of the settings applies it at once. The gateway and the neighbours of the node are refused only when they are on a private network.

SSH of a node is rejected from the VPN by default. A shared Samba DC gets a route to its address, which is often the LAN address of the node. SSH to that address then enters the VPN and fails, while SSH to the public address keeps working. "Open SSH to the VPN", set on each node, accepts SSH from the VPN users. It does not open SSH on the address of a DC that the hub pod holds, see [A Samba DC on an address of the hub node](#a-samba-dc-on-an-address-of-the-hub-node). The module finds the port of sshd among the ports the node firewall opens: it keeps those that answer with an SSH greeting, 22/tcp if none does. A port moved later is applied at the next save of the settings.

### A Samba DC on an address of the hub node

The hub pod runs with pasta. pasta copies into the pod every address of the main card of the node. A DC on one of these addresses, the main address or a second one, is then local to the pod: the pod takes its traffic as its own and never passes it to the node. A DC on another card, or on another node, is not in the pod and takes its link route as before. Its address then opens what the zone of the node opens: the Samba ports, 80 and 443 with cluster-admin, 53, and SSH with "Open SSH to the VPN". 9090 and 9100 stay closed.

`ovpn-firewall` finds these DCs: the addresses of `S2S_ROUTES` that `ip -4 addr` shows in the pod. For each one it adds ip rules, so the user goes to the DC through the link:

| Pref | Rule | Role |
| --- | --- | --- |
| 50 | to the DC, from `tunrw`: table `main`, a /32 route only | the user goes to the link |
| 51 | the same from `lo` | the resolver of the pod, and the source check of the replies |
| 52 | to the DC, from `tunrw`: unreachable | no link route, no way out |
| 100 | table `local`, moved from pref 0 | the rules above must come first |

With no such DC, the pod keeps the default rules 0, 32766 and 32767.

The forward chain filters this DC before the rule that accepts the link. Toward the link it accepts the Samba ports and ping. It rejects the rest: SSH, cluster-admin on 80 and 443, 9090, 9100. The list comes from `FW_DC_TCP_PORTS` and `FW_DC_UDP_PORTS` in `firewall.env`, the Samba ports of the module. The DC sees the VPN address of the user. The DC rules come before the `exit` chain, so `node_addrs` never catches the DC, and the masquerade skips the link.

Every step leaves the DC closed, never open. The rules open in the order: filter, 52, 100, remove 0, 51, 50. They close in the order 50, 51, 52, then pref 0 comes back before 100 goes. A rule already right is never removed: the open connections stay. If the base rules fail, no ip rule changes. If an `ip` command fails, the script logs one line and ends with 0: the VPN starts without this DC. The user server and the link server run the script at the same time at the start of the pod: a lock in `/etc/openvpn/run` makes them wait for each other.

The rules follow the DC at each start, save and event. A new `tunrw` takes them again. While the link server is down, the DC is unreachable.

### All the traffic through the hub

With `full_tunnel` on, the `client-connect` hook pushes these lines to every session of an account with the Internet right:

```
redirect-gateway def1 ipv6
ifconfig-ipv6 fdc8:5e1b:7d30::2/64 fdc8:5e1b:7d30::1
block-ipv6
```

The hub routes IPv4 only. These lines send the IPv6 traffic of the client into the tunnel too, where the client drops it. Without them, IPv6 would leave outside the VPN. The IPv6 address is the same private one for every client: nothing is ever routed to it, it only holds the routes. The server has no IPv6 pool. A name with both an IPv4 and an IPv6 address opens over IPv4: the IPv6 route goes through the tunnel, so the source would be the private tunnel address, and the system resolver puts IPv4 first.

What happens to an IPv6 packet:

- OpenVPN 2.5 to 2.7: it enters the tunnel and the client drops it at once.
- OpenVPN 2.4 does not know `block-ipv6`: the packet reaches the hub, which drops it. The client waits, nothing leaks.
- A client with IPv6 turned off on Linux refuses the session: `Linux can't add IPv6 to interface tun0`. The hub cannot detect it. The user adds `--pull-filter ignore ifconfig-ipv6`, and removes it if IPv6 is turned on again: without the tunnel address, the client sets no IPv6 route and IPv6 leaves outside the tunnel.
- NetworkManager: dropped too, and it connects with IPv6 turned off. Tested in a container, not on a real desktop.

A Windows client also gets `block-outside-dns`, so Windows cannot ask its other resolvers. The hook reads the platform the client sends, `IV_PLAT`. Only `win` gets the option: other systems log an option error. A client that sends no platform does not get it, and the hook logs one line with the account name. That client may leak DNS.

With `full_tunnel` off, the pushed lines are the same as before this option existed.

`get-configuration` returns `exit_state`:

- `off`: `full_tunnel` is off, or the instance is a node of a hub.
- `open`: the exit rules are loaded.
- `closed`: the hub could not load the exit rules. The users reach the nodes, not the Internet.
- `unknown`: the server is stopped, or its rules are not loaded yet.

It reads `ovpn-firewall status` in the user server, which changes no rule. It prints one JSON line, like `{"exit": "open", "lan": "closed"}`. `exit` is `open` when the rule with the `exit_accepted` counter is loaded, `lan` when the rule with `lan_accepted` is. Both are `unknown` when the rules cannot be read.

### Networks behind the hub

The forward chain of the hub pod accepts the link traffic first, as before. A DC on an address of the hub node is filtered just before, see [A Samba DC on an address of the hub node](#a-samba-dc-on-an-address-of-the-hub-node). Then it jumps to the `exit` chain, in this order:

1. replies to the users: drop from `node_addrs` and from the cluster VPN, accept from a listed network to an address of `lan_users`, and with `full_tunnel` on from any address outside the private and special ranges to an address of `internet_users`. A device of a removed network that keeps sending is dropped at the reload, its conntrack entry does not keep it open
2. addresses in `node_addrs`: reject
3. the cluster VPN: reject
4. from an address of `lan_users` in the VPN network to a network of `lan_networks`, not toward the tunnels: accept, counter `lan_accepted`. Only with a list and the access on
5. private and special ranges: reject
6. the rest, the Internet, from an address of `internet_users` in the VPN network: accept, counter `exit_accepted`. Only with `full_tunnel` on

The policy drops what is left. So with the LAN only, the Internet is dropped. The `exit` and `exit_nat` chains load when `full_tunnel` is on or the list is not empty, in one transaction. If it fails, `exit` is flushed: the LAN and the Internet close, the nodes stay open through the link. If the base rules fail, `exit` is flushed too. The nodes then keep the forward rules loaded before, and `configure-module` fails with an error in the log. Events and `add-spoke` only log it. A reload can also fail before any rule changes: `podman exec` fails, `s2s.env` is missing, or the flush fails. The old rules may then still be loaded, so a removed network may still be open. The error says it, with the loaded state when the hub can read it. `lan_state` and `exit_state` read the loaded rules: with the access off or an empty list, or with `full_tunnel` off, they are `open` while the old rules still accept the LAN or the Internet. Save again.

`node_addrs` holds the addresses of the hub node, plus the addresses of each node of the hub and of each shared Samba DC that are inside a listed network. A public address of a node stays reachable through the Internet exit, as before.

The paths in the pod:

| Target | Route in the pod | Result |
| --- | --- | --- |
| A device of the main LAN | connected route on the pod interface | accepted, masqueraded, pasta opens the connection from the node |
| A device behind a second card | default route of the pod | accepted, the node picks the card, the device sees the node address on that card |
| A DC of a node, in a listed LAN | its /32 on the link beats the LAN route | accepted by the link rule, the DC sees the VPN address |
| The same DC, link down | the LAN route | rejected, it is in `node_addrs` |
| A DC of the hub node, link down | pref 52 | unreachable |
| SSH or 9100 of a node, through its LAN address | the LAN route | rejected, it is in `node_addrs` |

The `client-connect` hook pushes one route per listed network to an account with the LAN right, with `full_tunnel` on or off. It skips a network that holds `trusted_ip`, the address the user connects from. When `trusted_ip` is private and the session has no full tunnel, it also skips a network that holds an address of `hub_addresses` in `push.json`: the main address of the node, and the host if it is an address. Else the route to the server would enter the tunnel and the VPN would stop. With `full_tunnel` on, the client keeps a host route to its server. The hook logs each skipped route with the account name.

With `lan_access` off, the list stays saved, but `push.json` and `firewall.env` are those of an empty list, byte for byte: no route, no rule, and no node can keep the LAN closed. The module reads the list through one function, which gives an empty list when the access is off. The containers and their scripts do not know the setting.

The hook also skips the /32 of a DC when that address is in `hub_addresses` and `trusted_ip` is private: the user is at the office, and the DC is also the server. It does it with `full_tunnel` on too: the pushed /32 equals the host route of the client to its server, and wins. The user then reaches the DC over the LAN. Samba only accepts a private address, so a user on the Internet never uses it as the server address.

The list is not in `server.env`: a change rewrites `push.json` and `firewall.env`, then reloads the rules, with no restart. A removed network is closed before the action ends. A new route comes at the next connection. The routes are pushed even while the LAN is closed: a change of the pushed options makes NetworkManager drop its routes at the next reconnect.

`get-configuration` returns `lan_state`, `off`, `open`, `closed` or `unknown`, and `lan_blocked_by`. With the access off, `lan_state` is `off`, or `open` while the old rules are still loaded after a failed save, and `lan_blocked_by` is empty. `exit_state` stays for the Internet only: it is `off` when only the LAN is on.

#### Addresses of the nodes

Each instance publishes `OVPN_NODE_ADDRS` in its environment: all the IPv4 addresses of its machine. A hub does it too: it may have been a node of another hub, which keeps it in its list until `remove-spoke`. If they cannot be read, the last value stays. The core copies the environment to Redis only when an action ends, so the instance also writes the key in the leader Redis at once, then publishes `spoke-changed`. It does nothing when the value did not change and the last try went out. The connection to the leader gives up after 2 seconds, with no retry: a unit starts even when the leader is off. A failed try leaves `node-addrs-pending` in the state directory, and the next start, save or event sends the value again. An instance publishes at the start of its units, at each save, at `request-spoke-certificate`, after a restore, a clone or a move, at the update, and when a hub publishes `hub-changed`. So a save of the hub refreshes all its nodes.

While a node of the hub has published nothing, the hub keeps the whole LAN closed and names it in `lan_blocked_by`. The Internet exit and the nodes stay open. A node whose instance left the cluster does not count. During a move, the original and the copy share the uuid: the hub refuses the addresses of both. An address added later to a node is open until its next refresh.

### Rights of each account

Each account has an Internet right and a LAN right. The module writes them in `/run/ovpn/rights.json`, at each start and at each change of an account: `{"alice": {"allow_internet": true, "allow_lan": false}}`. Every account is listed, with both keys. `accounts.json` keeps only `false`: a right given has no key, so an account made before the rights has both.

The table `inet roadwarrior` holds two sets of VPN addresses, `internet_users` and `lan_users`. The exit rules above accept an address only if it is in the set of the right, and the reply rules accept a packet only toward an address of the set. The pushed options are comfort, the sets are the protection: an account without the Internet right gets nothing out with `redirect-gateway` in its profile, and one without the LAN right gets no answer from the LAN with the route added by hand. The sets follow the rights only, not the settings of the hub: a LAN opened later works for the open sessions. The link rules and the DC rules come before the exit and do not read the sets.

The hooks:

- `client-connect`, `ovpn-connect`, runs before the pushed options. In one nft transaction it takes the VPN address out of both sets, then adds it to the sets of the rights. So an address never keeps a right of its last user. Only a clear `true` in `rights.json` gives a right: a missing or damaged file, an account not in it or another value gives none, and logs one line. If nft fails, the session gets no right in the push either. The hook then reads the sets: if the address is still in one, or the sets cannot be read, it refuses the login with `error`. Else the session reaches the nodes only.
- `client-disconnect`, `ovpn-disconnect`, takes the address out of both sets, then records the logout. It records it even when nft fails, and logs the failure. It also runs after a refused login.
- OpenVPN runs the hooks with no `PATH`: they call `/usr/sbin/nft`.

The office check of the LAN routes reads the full tunnel of the session, not the one of the hub: an account without the Internet right has no host route to its server.

`ovpn-firewall start` empties the sets, in the transaction of the base rules. Only the user server runs it, when it starts, before its tunnel exists: no session is open, and a crash of the server leaves addresses that no disconnect hook removed. A plain `ovpn-firewall`, run by the link server, a save or an event, keeps the sets. So a restart of the link server, a save and a change of the LAN list keep the rights of the open sessions.

At a second login of the same account, or a soft restart of the client, OpenVPN runs the disconnect hook of the old session first, then the connect hook of the new one, which starts only after the first ended. So the old session never removes the address of the new one.

`set-account-rights` writes the files, then runs `ovpn-mgmt enforce NAME` in the user server. For each open session of the account it compares the sets with `rights.json`. An address in the set of a right the account lost leaves that set first, then every session of the account is closed, like `disable-account`. So the access closes at once, even if the client ignores the kill. `enforce` only takes an address out of a set, never puts one in: the address may already belong to another account. If the sets cannot be read, the sessions close when the account lacks a right. A given right does nothing until the next login. A failed removal or kill fails the action. No open session is not an error, and neither is a server that does not answer on its management socket yet: no session is open then.

After a failed kill the address is already out of the sets, so a plain `enforce` would find nothing to do. `set-account-rights` keeps the account in `rights-kill-pending.json` in the state directory, and the next call runs `ovpn-mgmt enforce NAME --retry`: it closes the sessions if the account still lacks a right. A call that succeeds, or that finds the server stopped, takes the account off the list. A call with no pending kill closes nobody when nothing is in a set too many.

### Reconnect after an outage

A client keeps its tun during a reconnect (`persist-tun`). With all the traffic in the tunnel, a new DNS query for the host of the server would go into the dead tunnel, and the client would never come back. So with `full_tunnel` on, the profile also holds `preresolve`: the client resolves the host before it connects, and keeps that address. The line is in the single profile and in both profiles of the zip.

`preresolve` is left out with `full_tunnel` off. A split tunnel client then follows a hub that gets a new address. With `preresolve`, a client must be restarted by hand after the hub moves to another address.

A profile made while `full_tunnel` was off has no `preresolve`: it needs a new download. NetworkManager ignores `preresolve`. With a host name in the profile, it may stay stuck after a long outage: turn the VPN off and on.

### Stable VPN addresses

The user server saves the VPN address of each account in `/etc/openvpn/ipp.txt`, every 30 seconds and when it stops. An account gets the same address after a restart of the hub. NetworkManager loses its tunnel routes when a reconnect brings another address, and then sends the traffic outside the tunnel. This is on with `full_tunnel` off too. The file cannot help a NetworkManager session that is open while `full_tunnel` changes: the pushed options change, and it loses its routes the same way until the user turns it off and on.

OpenVPN treats the file as a suggestion:

- An address first given in the last 30 seconds before a crash can be lost.
- Another account that connects first takes a free address, not a known one.
- When all the addresses are known, the one released first is given again. Use a network larger than the number of accounts.
- A removed account keeps its line until the address is needed.
- Lines out of a new network are ignored.

The file lives in the volume of the server, so it follows a restart, an update, a backup, a clone and a move. No right or filter may rely on it: the hooks get the real address of the session.

## Keeping an app for the VPN clients

The hub does no NAT toward the nodes and Traefik runs on the host network, so it sees the real VPN address of the client, for example `10.8.0.2`. An HTTP route with "Allow access from" set to the VPN network then accepts the VPN clients only.

```mermaid
flowchart LR
    vpn["client through the VPN<br/>source 10.8.0.2"]
    out["client from the Internet<br/>source 203.0.113.9"]
    traefik{"Traefik route<br/>allow 10.8.0.0/24"}
    app["web app"]
    deny["403"]

    vpn --> traefik
    out --> traefik
    traefik -- "10.8.0.2 is allowed" --> app
    traefik -- "not in the list" --> deny
```

The client must reach the app through the VPN for this to work. That is the job of the DNS below.

## DNS

```mermaid
flowchart TB
    q["client asks a name"]
    d["dnsmasq on 10.8.0.1"]
    r1["name of an HTTP route of a node<br/>answer the spoke of that node, 10.8.1.x"]
    r2["Samba realm<br/>forward to the Samba DC"]
    r3["other name<br/>resolver of the node"]

    q --> d
    d --> r1
    d --> r2
    d --> r3
```

The names of the HTTP routes and the FQDN of the hub node resolve to the address of the spoke of the node that serves them. Their traffic enters the VPN and Traefik sees `10.8.0.x`. Without the VPN resolver, the same name gives the public address: the traffic goes around the tunnel and an app kept for the VPN answers 403.

The server pushes the resolver several ways, so each client finds one it knows:

- `dhcp-option DNS 10.8.0.1`, for every client;
- `dhcp-option DOMAIN <domain>`, so NetworkManager and Windows send those domains to the VPN resolver;
- `dns server 0 address` and `resolve-domains`, the split DNS of OpenVPN 2.6 clients. `resolve-domains` is left out when `full_tunnel` is on, so these clients send every name to the VPN resolver;
- `dns search-domains`: an OpenVPN 2.7 client drops the `dhcp-option DOMAIN` lines when it gets `dns` options, and rebuilds them from this list for NetworkManager.

OpenVPN drops an option line above 256 characters, so `resolve-domains` and `search-domains` are split over several lines. The client adds them together.

The domains are the parent domains of the route names and of the node FQDN, plus the Samba realm when the file server is open. When the VPN host shares one of these domains, the full host names are pushed instead of the domain.

The host of the VPN server is left out on purpose. A client that keeps the VPN resolver during a reconnect would otherwise look for the server inside the tunnel. This does not hold when `full_tunnel` is on: the client then asks every name through the VPN, the server included.

When an HTTP route is added or removed, the `hosts-changed` event rewrites the dnsmasq list. The `client-connect` hook of the server pushes the routes and the domains, read again at each session: a new domain reaches a client at its next connection, with no restart of the server.

## Windows clients in the domain

With `expose_samba` on, the VPN opens the ports of the domain controller, NTP included, and the realm resolves through the tunnel.

- A computer already joined to the domain opens the session with its cached credentials, then the user connects the VPN. Kerberos, the shares and the group policies work from there, the policies at their next refresh.
- A network logon before the session, for a new user or an expired password, needs the VPN up before Windows asks for the password. Only the `certificate` mode allows it, with the profile started by the OpenVPN service: the password and TOTP checks are lost.
- Joining a computer to the domain through the VPN is not tested.

## Use the VPN

The profile holds no DNS setting: the server pushes it at each connection. What the client does with it depends on the client.

- NetworkManager, OpenVPN Connect, OpenVPN GUI on Windows and Tunnelblick apply it on their own.
- The `openvpn` command on Linux does not change the resolver by itself. Run it with the systemd-resolved helper of your distribution, for example:

      openvpn --config alice@vpn.example.org.ovpn --script-security 2 \
        --up /etc/openvpn/update-systemd-resolved --down /etc/openvpn/update-systemd-resolved --down-pre

Check from the client, once connected, with `app.example.org` an HTTP route of the hub node:

1. The name gives the address of the spoke of the node.

       resolvectl query app.example.org      # Linux with systemd-resolved
       nslookup app.example.org              # Windows, macOS

   Expect `10.8.1.2`. A public address means the client does not use the VPN resolver.

2. The packets go through the tunnel.

       ip route get 10.8.1.2                 # Linux: dev tun0
       route print                           # Windows: 10.8.1.0 on the VPN adapter

3. Traefik sees the VPN address. Open the app: with "Allow access from" set to the VPN network it answers, without the VPN it answers 403.

If the name still gives the public address, flush the DNS cache of the client (`resolvectl flush-caches`, `ipconfig /flushdns`) and check that the browser does not use its own DNS over HTTPS.

## A hub and its nodes

The hub is the instance the users connect to, with one profile. Each other node that serves apps runs an instance with the role "node of a hub", a spoke. The spoke has no users and no public port: it joins the hub through the cluster VPN. The users of the hub then reach the apps and the Samba DC of every spoke.

```mermaid
flowchart TB
    user["user 10.8.0.5<br/>one profile"]

    subgraph n1["node 1"]
        subgraph pod["hub pod, private network namespace"]
            rw["user server<br/>tunrw 10.8.0.1/24"]
            fw{"nft forward<br/>users to nodes only"}
            s2s["link server<br/>tuns2s 10.8.1.1/24"]
            dns["resolver 10.8.0.1"]
        end
        sp1["spoke of node 1<br/>tun 10.8.1.2/23"]
        a1["apps of node 1"]
    end

    subgraph n2["node 2"]
        sp2["spoke of node 2<br/>tun 10.8.1.3/23"]
        a2["apps and Samba DC of node 2"]
    end

    user -- "Internet, UDP port of the hub" --> rw --> fw --> s2s
    s2s -- "cluster VPN" --> sp1 --> a1
    s2s -- "cluster VPN" --> sp2 --> a2
```

The core never forwards between two zones of a node. So the hub runs its two tunnels in a private network namespace, owned by the module, and forwards there with its own nft rules. The firewall of the node is not involved. The rules let a user open a connection to a node, and nothing else unless `full_tunnel` is on: users never reach each other, and a node never opens a connection to a user.

The hub does no NAT toward the nodes. Every node sees the real VPN address of the client, for example `10.8.0.5`, and an HTTP route of any node filters with "Allow access from" set to the VPN network. The spoke tun takes the prefix of both networks, here `/23`, so the replies go back into the tunnel with no extra route.

The hub also runs a spoke for its own node: from the private namespace, the apps of the node are reached like those of the others.

### Addresses

The link takes the network next to the VPN network, in the same supernet. With `10.8.0.0/24`:

| Address | Role |
|---|---|
| `10.8.0.1` | user server and resolver of the hub |
| `10.8.0.2` and up | users |
| `10.8.1.1` | link server of the hub |
| `10.8.1.2` | spoke of the hub node |
| `10.8.1.3` and up | spokes of the other nodes, in the order they join |

The validation of the hub refuses a VPN network whose supernet overlaps a node network or the cluster VPN. It also refuses a network whose neighbour is public: the neighbour of `192.168.0.0/16` is `192.169.0.0/16`.

### DNS

The resolver of the hub answers each app name with the address of the spoke of the node that serves it. When a spoke opens its Samba DC, the realm is forwarded to the DC, and the hub pushes a route to the DC address through that node.

The names come from the real routes of each Traefik, read with `list-routes`. The hosts set of Traefik keeps the name of a route moved to another node, so it would send the users to a node without that route. When a name has a route on two nodes, the node of the hub wins: it is a wrong configuration or a clone in progress, so the hub does not warn about it.

The hub resolves the names again on three events. `hosts-changed` comes from Traefik when its hosts set changes. `module-removed` ends a move, a clone or a restore with replace, which leave the hosts set unchanged: the routes of the removed module are left out, as Traefik may still list them for a moment. `spoke-changed` comes from a node of the hub when its settings are saved or its addresses change: the hub reads again in the environment of the node whether it shares its Samba DC, the only place this is set, and pushes or drops the route to the DC. The core copies the environment to Redis only when an action ends. So the node writes `OVPN_EXPOSE_SAMBA` and `OVPN_EXPOSE_SSH` in the leader Redis before it publishes, and the hub reads its own values from its environment. One save is enough. It also reads the addresses of the node, see [Addresses of the nodes](#addresses-of-the-nodes). `module-added` is useless here, the new module has no route yet.

### Joining

No instance has rights on another one. A node writes only its own keys in Redis: its environment, and `spoke-changed` on its own event channel. A hub publishes `hub-changed` on its own channel. A grant like `roadwarrior@any` also matches the instance itself and replaces its `selfadm` role: restore and clone could no longer call `configure-module`. The admin, or the UI of the node, carries the request:

1. `request-spoke-certificate` on the node makes its key, once, and returns a certificate request. The key never leaves the node.
2. `add-spoke` on the hub signs it with the CA of the link, which is apart from the CA of the users, and returns the address of the node.
3. `configure-module` on the node takes that answer as `join`.

The node keeps the answer in its backup, so a restore or a new save needs no new join. The hub and its nodes know each other by module uuid: a restore in place changes the module id, never the uuid. A spoke follows its hub when it moves: its client exits when the hub stops answering, and reads the cluster VPN address and port of the hub at its next start. A hub cloned to a new uuid needs the nodes to join again. A node cloned to a new uuid drops the join it copied, so it does not take the link of its original: join it again from its settings. A node restored before its hub stays stopped. A hub publishes `hub-changed` at each save, and the node starts then.

`remove-spoke` on the hub revokes the certificate of a node and ends its link through the management socket of the link server. The link server reads the new revocation list at the next connection. The node keeps trying until its role changes.

### Node actions keep the users connected

The admin often works through the VPN. So `add-spoke`, `remove-spoke` and the events never restart the user server: the new routes and domains apply at the next session of each client. Only the link server restarts, when the route to a Samba DC changes. The user server restarts only when `configure-module` changes its own settings. A save of the hub keeps the certificate of the spoke of its node while it is valid, so the link of that node stays up.

### Throughput

A packet crosses three OpenVPN processes, the user server, the link server and the spoke, and two pasta translations. On test VMs a client reached about 300 Mbit/s to another node, over HTTP, HTTPS and SMB, against about 880 Mbit/s for an OpenVPN server on the host network. The apps of the hub node take the same path. Kernel DCO would cut this cost, but a rootless module cannot add a DCO peer.

## Clone and move

A clone or a move copies the PKI, the accounts, the authenticator secrets and the history. The new instance creates its own tun and zone on the target node, and a hub its public port. The profiles keep the old host. They work again once the host name points to the new node, or after a new download if the host was an IP address. While the original instance still runs on the same node, the copy cannot take the same port and network, and it stays stopped until the original is removed.
