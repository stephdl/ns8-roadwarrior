# ns8-roadwarrior

**English** · [Français](README.fr.md) · [Español](README.es.md) · [Italiano](README.it.md) · [Deutsch](README.de.md)

OpenVPN road warrior server for [NethServer 8](https://github.com/NethServer/ns8-core).
Remote users reach the cluster from anywhere: the web apps of every node through Traefik, and
when a node allows it, its Samba shares and its SSH. A web app can stay closed to the Internet and
open to the VPN users only.

```mermaid
flowchart LR
    U["VPN user<br/>laptop or phone<br/>.ovpn profile"] -- "UDP, OpenVPN<br/>certificate, password, TOTP" --> H
    subgraph Cluster["NS8 cluster"]
        H["hub<br/>roadwarrior1"]
        N1["node 1<br/>apps, Samba"]
        N2["node 2<br/>apps"]
        H -- "cluster VPN" --> N1
        H -- "cluster VPN" --> N2
    end
    U -. "Internet and home LAN<br/>outside the tunnel,<br/>unless full_tunnel" .-> I[Internet]
    H -. "with full_tunnel" .-> I
    H -. "with lan_access" .-> L["LAN behind the hub node<br/>printer, NAS"]
```

The users connect to one node, the hub. The other nodes join the hub and are reached the same
way. By default only the cluster goes through the tunnel: the Internet and the home network of the
user stay outside. With `full_tunnel` on, the Internet traffic of the users also goes through the
hub and leaves with the address of the hub node. With `lan_access` on, the users also reach the
networks of `lan_networks` behind the hub node, like a printer or a NAS.

Each account gets a certificate in a `.ovpn` profile. In password mode the user also types the
password of the user domain, and a code from an authenticator app when the account has one. An
account can have an end date: from that moment it is refused, and its open session closes. Each
account can be kept off the Internet or the local network of the hub, and still reaches the apps.

## Documentation

- [Admin guide](docs/admin-guide.md): for the NS8 administrator. Install, hub and nodes, settings,
  accounts, authenticator, DNS, cluster-admin, backup, troubleshooting.
- [User guide](docs/user-guide.md): for the VPN users. Install the client on Windows, Linux, macOS
  or a phone, import the `.ovpn` file, connect, check.
- [How the network works](docs/network.md): for the developers of the module. The path of a packet,
  the login, the firewall rules, the DNS, the hub and its nodes.

## Quick start

The module needs NethServer 8 core 3.26.0 or later, on Rocky Linux 9 or Debian 13.

```sh
add-module ghcr.io/stephdl/roadwarrior:latest 1
```

The output of the command returns the instance name, for example `roadwarrior1`. Then fill in the
Settings page, or:

```sh
api-cli run module/roadwarrior1/configure-module --data '{"host": "vpn.example.org", "port": 1194, "network": "10.8.0.0/24", "auth_mode": "certificate"}'
```

Open the UDP port on your router, toward the node. Create an account on the Accounts page,
download its profile and give it to the user with the [user guide](docs/user-guide.md).

## Known limits

- One instance per node. Its users connect to one hub per VPN.
- The VPN reaches the nodes only. The Internet needs `full_tunnel` on, and the LAN of the hub node
  `lan_access` on with a network in `lan_networks`. The LAN behind another node is never reached.
- The LAN devices see the address of the hub node, not the user. A cluster node that is not a
  node of this hub is reached like any computer of the LAN, SSH included.
- IPv4 only. With `full_tunnel` on, the clients refuse IPv6, so it does not leave outside the
  tunnel.
- After you turn `full_tunnel` on, give each user a new profile. With the old one, the VPN does not
  reconnect by itself after a long outage of the server. With NetworkManager, it may stay stuck even
  with the new profile: the user turns the VPN off and on.
- A NetworkManager session open while `full_tunnel`, `lan_access` or `lan_networks` changes loses
  its tunnel routes, at once for `full_tunnel`, at its next reconnect for the two others: the user
  turns the VPN off and on.
- `host`, `port`, `network` and `auth_mode` cannot change while accounts exist.
- The authenticator is set up by the administrator, with the user, from the Accounts page.
- In certificate mode the profile alone gives access. Send it through a safe channel.

## Testing

The unit tests in [tests/unit/](tests/unit/) check the logic of the module in a few seconds. They
need only podman, and the CI runs them before each image build:

```sh
tests/unit/run.sh
```

`tests/unit/run.sh ui` runs only the tests of the browser code, `server` those of the server
scripts, and `shell` runs shellcheck.

The Robot Framework tests in [tests/](tests/) install the module, then connect real OpenVPN
clients from the node: certificate mode, password mode with an authenticator, backup and restore.
A UI suite takes screenshots. The last suite removes the module.

The CI runs them in a QEMU virtual machine with the shared workflow of
[ns8-github-actions](https://github.com/NethServer/ns8-github-actions), after each image build.

## Translations

The UI is translated in English, French, Italian, German, Spanish, Portuguese and Basque, in
`ui/public/i18n/<lang>/translation.json`. This README and the pages of `docs/` are translated
in French, Spanish, Italian and German, in `README.<lang>.md` and `docs/<lang>/`.
