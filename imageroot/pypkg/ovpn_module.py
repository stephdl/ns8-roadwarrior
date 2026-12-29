#
# Copyright (C) 2026 Nethesis S.r.l.
# SPDX-License-Identifier: GPL-3.0-or-later
#

"""Shared helpers of the OpenVPN module. Every path is relative to the module state directory."""

import base64
import fcntl
import gzip
import ipaddress
import json
import os
import re
import shlex
import socket
import subprocess
import sys
import time
from datetime import datetime, timezone

import agent
from cryptography.exceptions import InvalidSignature, UnsupportedAlgorithm
from cryptography.hazmat.primitives import hashes, serialization
from cryptography.hazmat.primitives.asymmetric import padding, rsa
from cryptography.hazmat.primitives.ciphers.aead import AESGCM
import agent.ldapproxy

CONTAINER = "openvpn-server"
S2S_CONTAINER = "openvpn-s2s"
RUNTIME_DIR = "ovpn"
SERVER_ENV = "ovpn/server.env"
# Left while the running user server has not read the last server.env: the next save restarts it
RESTART_NEEDED = "ovpn/restart-needed"
S2S_ENV = "ovpn/s2s.env"
# Addresses the exit of the users never reaches, read by ovpn-firewall
FIREWALL_ENV = "ovpn/firewall.env"
SPOKE_ENV = "ovpn/spoke.env"
CCD_DIR = "ovpn/ccd"
SPOKE_CA = "ovpn/spoke-ca.crt"
SPOKE_CERT = "ovpn/spoke.crt"
SPOKE_KEY = "secrets/spoke.key"
# What the hub gave this node when it joined: {"hub", "hub_uuid", "ip", "rw_network", "ca", "cert"}
SPOKE_JOIN = "spoke.json"
# Nodes registered on a hub: {module_uuid: {"module_id", "node_id", "ip"}}.
# What a node opens to the users lives in its own environment: the hub reads it there.
# The uuid is the key: a restore in place changes the module id, never the uuid.
SPOKES = "spokes.json"
# Names of the tun devices inside the network namespace of the hub pod
HUB_RW_TUN = "tunrw"
HUB_S2S_TUN = "tuns2s"
AUTH_JSON = "ovpn/auth.json"
HOSTS = "ovpn/hosts"
DNSMASQ_CONF = "ovpn/dnsmasq.conf"
# Routes and DNS settings of the users, read by the server at each new session: a change needs no restart
PUSH_JSON = "ovpn/push.json"
# Read by the server at each new session: a change needs no restart
DISABLED = "ovpn/disabled.json"
# End time of each account with a date, in seconds since 1970, read by the server at each login
EXPIRY = "ovpn/expiry.json"
EXPIRES_AT_FORMAT = "%Y-%m-%dT%H:%M:%SZ"
# Both rights of every account, read by the server at each login. A missing file gives no right.
RIGHTS = "ovpn/rights.json"
# accounts.json keeps only false: a right given has no key, so an account saved before the rights has both
RIGHT_KEYS = ("allow_internet", "allow_lan")
# Left by a restored or moved copy that waits for the original to leave the node
WAITING = "waiting-for-original"
LDAP_PASSWORD = "secrets/ldap-bind-password"
# Name of the node in the /etc/hosts of the containers: it resolves to the cluster VPN address
LOCALNODE = "cluster-localnode"
TOTP_FILE = "secrets/totp.json"
ACCOUNTS = "accounts.json"
# Left while the addresses of this node are not in the leader Redis: the next call sends them again
ADDRS_PENDING = "node-addrs-pending"

SETTINGS_DEFAULTS = {
    "OVPN_HOST": "",
    "OVPN_PORT": "1194",
    "OVPN_NETWORK": "10.8.0.0/24",
    "OVPN_AUTH_MODE": "certificate_password",
    "OVPN_USER_DOMAIN": "",
    "OVPN_TOTP_REQUIRED": "False",
    "OVPN_EXPOSE_SAMBA": "False",
    "OVPN_EXPOSE_SSH": "False",
    "OVPN_FULL_TUNNEL": "False",
    "OVPN_REQUIRE_POST_QUANTUM": "False",
    # Networks behind the hub node the users reach, space separated
    "OVPN_LAN_NETWORKS": "",
    # Unset means on: a hub with a list before this setting stays open, one without stays closed
    "OVPN_LAN_ACCESS": "True",
    "OVPN_SSH_PORTS": "",
    "OVPN_MODE": "hub",
    "OVPN_HUB": "",
}

MODES = ("hub", "spoke")
# Units of each mode. A hub also runs a spoke, so the apps of its own node are reached like the others.
UNITS = {
    "hub": ["openvpn-hub.service", "openvpn-hub-server.service", "openvpn-hub-dns.service",
            "openvpn-s2s.service", "openvpn-spoke.service"],
    "spoke": ["openvpn-spoke.service"],
}
ALL_UNITS = sorted({unit for units in UNITS.values() for unit in units})
SERVER_UNIT = "openvpn-hub-server.service"
DNS_UNIT = "openvpn-hub-dns.service"

# Ports of samba, from ns8-samba create-module/70firewall
SAMBA_PORTS = [
    "53/tcp", "53/udp", "88/tcp", "88/udp", "135/tcp", "137/udp", "138/udp", "139/tcp",
    "389/tcp", "389/udp", "445/tcp", "464/tcp", "464/udp", "636/tcp", "3268/tcp", "3269/tcp",
    "49152-65535/tcp", "123/udp",
]
# Traefik for the web apps, the VPN resolver for the names
BASE_PORTS = ["80/tcp", "443/tcp", "53/tcp", "53/udp"]
# Python is_private also takes loopback and link-local: only these may be opened to the users
PRIVATE_NETWORKS = [ipaddress.ip_network(net) for net in ("10.0.0.0/8", "172.16.0.0/12", "192.168.0.0/16")]
MAX_LAN_NETWORKS = 20
SYS_NET = "/sys/class/net"


def log(*args):
    print(*args, file=sys.stderr)


def write_private(path, text):
    os.makedirs(os.path.dirname(path) or ".", mode=0o700, exist_ok=True)
    tmp = path + ".tmp"
    fd = os.open(tmp, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
    with os.fdopen(fd, "w") as f:
        f.write(text)
    os.replace(tmp, path)


def load_json(path, default):
    try:
        with open(path) as f:
            return json.load(f)
    except FileNotFoundError:
        return default


def save_json(path, data, private=False):
    text = json.dumps(data, indent=2, sort_keys=True)
    if private:
        write_private(path, text)
    else:
        write_text(path, text)


def now():
    return datetime.now(timezone.utc).isoformat(timespec="seconds")


def settings(env=None):
    env = os.environ if env is None else env
    return {key: env.get(key) or default for key, default in SETTINGS_DEFAULTS.items()}


def is_true(value):
    return str(value) == "True"


def saved_lan_networks(conf=None):
    """The list as saved, kept while the access is off."""
    conf = conf or settings()
    return conf["OVPN_LAN_NETWORKS"].split()


def lan_networks(conf=None):
    """Networks the users reach."""
    conf = conf or settings()
    # The only test of the access: every reader then closes the LAN as with an empty list
    return saved_lan_networks(conf) if is_true(conf["OVPN_LAN_ACCESS"]) else []


def lan_reserved_networks(rdb, rw_cidr):
    """Networks a list may not overlap: the users network with its link, and the cluster VPN."""
    cluster_net = rdb.get("cluster/network")
    return [s2s_networks(rw_cidr)["supernet"]] + ([ipaddress.ip_network(cluster_net, strict=False)] if cluster_net else [])


def on_card(name, seen=None):
    """True for a network card, or for a bridge, bond or VLAN built on one."""
    seen = set() if seen is None else seen
    if name in seen:
        return False
    seen.add(name)
    path = os.path.join(SYS_NET, name)
    if os.path.exists(os.path.join(path, "device")):
        return True
    return any(on_card(entry[len("lower_"):], seen) for entry in os.listdir(path) if entry.startswith("lower_"))


def node_networks(reserved):
    """Private networks of the cards of this node that a list may hold, sorted. Empty if they cannot be read."""
    try:
        ifaces = json.loads(subprocess.run(["ip", "-j", "-4", "addr"], capture_output=True, text=True, check=True).stdout)
        found = set()
        for iface in ifaces:
            addrs = [info for info in iface.get("addr_info", []) if "local" in info and info.get("prefixlen", 32) < 32]
            if not addrs or not on_card(iface["ifname"]):
                continue
            for info in addrs:
                net = ipaddress.ip_interface(f"{info['local']}/{info['prefixlen']}").network
                # Alone, so one bad network does not hide the others
                if check_lan_networks([net.with_prefixlen], reserved)[0]:
                    found.add(net)
    except (OSError, subprocess.CalledProcessError, ValueError, KeyError, TypeError) as exc:
        log(agent.SD_WARNING + f"cannot read the networks of the node: {exc}")
        return []
    return [net.with_prefixlen for net in sorted(found)]


def check_lan_networks(entries, vpn_nets):
    """Return (networks, None) with duplicates dropped, or (None, (value, error)) for the first bad entry."""
    networks = []
    for entry in entries:
        try:
            # A bare address becomes a /32, host bits are refused
            net = ipaddress.ip_network(str(entry).strip(), strict=True)
        except ValueError:
            return None, (entry, "invalid_lan_network")
        if net.version != 4:
            return None, (entry, "invalid_lan_network")
        if not any(net.subnet_of(private) for private in PRIVATE_NETWORKS):
            return None, (entry, "lan_network_not_private")
        if any(net.overlaps(vpn_net) for vpn_net in vpn_nets):
            return None, (entry, "lan_network_overlap")
        if net.with_prefixlen not in networks:
            networks.append(net.with_prefixlen)
    if len(networks) > MAX_LAN_NETWORKS:
        return None, (len(networks), "too_many_lan_networks")
    return networks, None


def tun_name():
    # Interface names stop at 15 characters, firewalld zone names at 17.
    # Keep the instance number: roadwarrior1 and roadwarrior12 must not share a tun.
    module_id = os.environ["MODULE_ID"]
    number = re.search(r"\d*$", module_id).group()
    return "tunrw" + number if number else ("tun" + module_id)[:15]


def network_parts(cidr):
    net = ipaddress.ip_network(cidr, strict=True)
    server_ip = str(next(net.hosts()))
    return net, server_ip


def is_configured():
    return bool(os.environ.get("OVPN_HOST")) or mode() == "spoke"


def mode():
    return os.environ.get("OVPN_MODE") or "hub"


def s2s_networks(rw_cidr):
    """Addresses of the site-to-site link of a hub, next to the network of the users.

    The link takes the other half of the supernet of the users network. A node tun gets the
    supernet prefix, so its replies to the users go back into the tunnel with no extra route.
    """
    rw = ipaddress.ip_network(rw_cidr, strict=True)
    supernet = rw.supernet()
    s2s = next(net for net in supernet.subnets(new_prefix=rw.prefixlen) if net != rw)
    hosts = s2s.hosts()
    hub_ip = str(next(hosts))
    local_ip = str(next(hosts))
    return {"supernet": supernet, "s2s": s2s, "hub_ip": hub_ip, "local_ip": local_ip}


def host_tun_ip(conf=None):
    """Address of the tun the core creates on the node, with its prefix."""
    conf = conf or settings()
    if mode() == "spoke":
        return os.environ.get("OVPN_SPOKE_IP", "")
    link = s2s_networks(conf["OVPN_NETWORK"])
    return f"{link['local_ip']}/{link['supernet'].prefixlen}"


def users_network():
    """Network of the users, as the node tun sees them: the one of the hub on a spoke."""
    if mode() == "spoke":
        return os.environ.get("OVPN_RW_NETWORK", "")
    return settings()["OVPN_NETWORK"]


def node_vpn_ip(rdb, node_id):
    return rdb.hget(f"node/{node_id}/vpn", "ip_address") or ""


def list_hubs(rdb):
    """Hubs of the cluster a node can join: [{"module_id", "module_uuid", "node_id", "node_name", "host", "network", "leader"}]."""
    hubs = []
    leader_id = rdb.hget("cluster/environment", "NODE_ID") or ""
    for key in rdb.scan_iter("module/roadwarrior*/environment"):
        env = rdb.hgetall(key)
        module_id = key.split("/")[1]
        if env.get("OVPN_MODE") == "hub" and module_id != os.environ.get("MODULE_ID"):
            hubs.append({"module_id": module_id, "module_uuid": env.get("MODULE_UUID", ""),
                         "node_id": env.get("NODE_ID", ""), "host": env.get("OVPN_HOST", ""),
                         # Empty until that hub is configured
                         "network": settings(env)["OVPN_NETWORK"] if env.get("OVPN_HOST") else "",
                         "node_name": rdb.get(f"node/{env.get('NODE_ID')}/ui_name") or "",
                         "leader": env.get("NODE_ID") == leader_id})
    return sorted(hubs, key=lambda h: h["module_id"])


def roadwarrior_instances(rdb):
    """Current {module_uuid: (module_id, node_id)} of the roadwarrior instances of the cluster."""
    instances = {}
    for key in rdb.scan_iter("module/roadwarrior*/environment"):
        uuid, node_id = rdb.hmget(key, "MODULE_UUID", "NODE_ID")
        if uuid:
            instances[uuid] = (key.split("/")[1], node_id or "")
    return instances


def current_spokes(rdb):
    """Registered nodes with their current module id and node: a restore or a move changes them.

    What each node opens to the users comes from its environment, the only place it is set.
    """
    spokes = load_json(SPOKES, {})
    instances = roadwarrior_instances(rdb)
    # During a move the original and the copy share the uuid: refuse the addresses of both nodes
    addrs_by_uuid = {}
    for key in rdb.scan_iter("module/roadwarrior*/environment"):
        uuid, addrs = rdb.hmget(key, "MODULE_UUID", "OVPN_NODE_ADDRS")
        if uuid:
            known = addrs_by_uuid.setdefault(uuid, [])
            known += [addr for addr in (addrs or "").split() if addr not in known]
    for uuid, info in spokes.items():
        if uuid in instances:
            info["module_id"], info["node_id"] = instances[uuid]
        if uuid == os.environ["MODULE_UUID"]:
            # Redis gets the environment only when the action ends: a save reads its own values here
            env = [os.environ.get("OVPN_EXPOSE_SAMBA"), os.environ.get("OVPN_EXPOSE_SSH")]
        else:
            env = rdb.hmget(f"module/{info['module_id']}/environment", "OVPN_EXPOSE_SAMBA", "OVPN_EXPOSE_SSH")
        info["expose_samba"], info["expose_ssh"] = is_true(env[0]), is_true(env[1])
        info["node_addrs"] = addrs_by_uuid.get(uuid, [])
        info["present"] = uuid in instances
    return spokes


def lan_blockers(spokes):
    """Module ids of the nodes that keep the LAN closed: their addresses are not known.

    The hub node reads its own addresses. A node whose instance left the cluster does not count,
    or it would keep the LAN closed forever.
    """
    return sorted(info["module_id"] for uuid, info in spokes.items()
                  if uuid != os.environ["MODULE_UUID"] and info["present"] and not info["node_addrs"])


def leader_redis():
    """Privileged leader Redis that gives up after 2 seconds, with no retry: a unit start must not wait for a node that is off."""
    kwargs = {"socket_connect_timeout": 2, "socket_timeout": 2}
    try:
        from redis.backoff import NoBackoff
        from redis.retry import Retry
        kwargs["retry"] = Retry(NoBackoff(), 0)
    except ImportError:
        pass
    return agent.redis_connect(privileged=True, **kwargs)


def publish_node_addresses(notify=True):
    """Publish the IPv4 addresses of this node, so a hub refuses them through the LAN.

    Every mode publishes: a node of a hub that became a hub stays in the list of its old hub.
    The core copies the environment to Redis only when an action ends: write the key there too,
    so the hub reads it when spoke-changed comes. The last value stays if none can be read.
    Never raise: a unit calls this before it starts.
    """
    try:
        cluster_net = agent.redis_connect(use_replica=True).get("cluster/network") or ""
        vpn_nets = [ipaddress.ip_network(net, strict=False)
                    for net in (cluster_net, users_network(), os.environ.get("OVPN_SPOKE_IP", "")) if net]
        addrs = " ".join(node_addresses(vpn_nets))
        if not addrs or (addrs == os.environ.get("OVPN_NODE_ADDRS") and not os.path.exists(ADDRS_PENDING)):
            return
        # Before the environment: a process killed in between must still send the value later
        open(ADDRS_PENDING, "w").close()
        agent.set_env("OVPN_NODE_ADDRS", addrs)
        rdb = leader_redis()
        rdb.hset(f"module/{os.environ['MODULE_ID']}/environment", "OVPN_NODE_ADDRS", addrs)
        if notify:
            rdb.publish(f"{os.environ['AGENT_ID']}/event/spoke-changed", json.dumps({
                "module_id": os.environ["MODULE_ID"],
                "module_uuid": os.environ["MODULE_UUID"],
                "hub": current_hub(rdb) if mode() == "spoke" else "",
            }))
        # The units of a hub start together: another one may have sent it and removed the marker
        try:
            os.unlink(ADDRS_PENDING)
        except FileNotFoundError:
            pass
    except Exception as exc:
        log(agent.SD_WARNING + f"cannot publish the addresses of this node, it retries at the next start, save or event: {exc}")


def connected_spokes():
    """{spoke uuid: connected since} for the nodes whose link is up."""
    connected = {}
    # Status file of the site-to-site server, CLIENT LIST section: name,address,received,sent,since
    proc = podman_exec("cat", "/etc/openvpn/run/s2s-status.log", container=S2S_CONTAINER, check=False)
    section = False
    for line in proc.stdout.splitlines():
        if line.startswith("Common Name,"):
            section = True
        elif line.startswith("ROUTING TABLE"):
            section = False
        elif section:
            fields = line.split(",")
            if len(fields) >= 5:
                connected[fields[0]] = fields[4]
    return connected


def leader_link(rdb):
    """Address of the leader node on the link of this hub and whether that link is up, ("", False) when it did not join."""
    leader_id = rdb.hget("cluster/environment", "NODE_ID")
    entries = [(uuid, info) for uuid, info in current_spokes(rdb).items() if info["node_id"] == leader_id]
    if not entries:
        return "", False
    connected = connected_spokes()
    # A stale entry of the leader, left by a restore with a new uuid, must not hide the live one
    for uuid, info in entries:
        if uuid in connected:
            return info["ip"], True
    return entries[0][1]["ip"], False


def current_hub(rdb):
    """Module id of the hub this node joined, found again by its uuid after a restore of the hub."""
    hub_uuid = load_join().get("hub_uuid", "")
    return roadwarrior_instances(rdb).get(hub_uuid, (os.environ.get("OVPN_HUB", ""), ""))[0]


def load_spokes():
    lock_state()
    return load_json(SPOKES, {})


def save_spokes(spokes):
    lock_state()
    save_json(SPOKES, spokes)


def assign_spoke_ip(spokes, uuid, conf=None):
    """Keep the address of a node that joins again, else take the first free one."""
    conf = conf or settings()
    link = s2s_networks(conf["OVPN_NETWORK"])
    if uuid == os.environ["MODULE_UUID"]:
        return link["local_ip"]
    # An address of an older network of the hub is not kept
    if uuid in spokes and ipaddress.ip_address(spokes[uuid]["ip"]) in link["s2s"]:
        return spokes[uuid]["ip"]
    others = {info["ip"] for u, info in spokes.items() if u != uuid}
    taken = {link["hub_ip"], link["local_ip"]} | others
    for host in link["s2s"].hosts():
        if str(host) not in taken:
            return str(host)
    raise RuntimeError("no free address left in the site-to-site network")


def sign_spoke(name, csr):
    """Sign the CSR of a node with the site-to-site CA. Return (ca, cert)."""
    # The server container creates the PKI when it starts: give it some time after a restart
    for _ in range(30):
        proc = podman_exec("ovpn-pki", "s2s-sign", name, input=csr, container=S2S_CONTAINER, check=False)
        if proc.returncode == 0:
            break
        time.sleep(2)
    else:
        raise RuntimeError(f"cannot sign the certificate of {name}")
    cert = proc.stdout
    ca = podman_exec("ovpn-pki", "s2s-ca", container=S2S_CONTAINER).stdout
    return ca, cert


def register_spoke(module_id, uuid, node_id, csr):
    """Register a node on this hub and return what it needs to join, to pass to its configure-module."""
    conf = settings()
    # Sign before the lock: a restarting link server waits for that lock before it creates the PKI
    ca, cert = sign_spoke(uuid, csr)
    spokes = load_spokes()
    if uuid == os.environ["MODULE_UUID"]:
        # A cloned hub has a new uuid: its own spoke under the old one goes
        local_ip = s2s_networks(conf["OVPN_NETWORK"])["local_ip"]
        spokes = {k: v for k, v in spokes.items() if k == uuid or v["ip"] != local_ip}
    ip = assign_spoke_ip(spokes, uuid, conf)
    spokes[uuid] = {"module_id": module_id, "node_id": str(node_id), "ip": ip}
    save_spokes(spokes)
    link = s2s_networks(conf["OVPN_NETWORK"])
    return {
        "hub": os.environ["MODULE_ID"],
        "hub_uuid": os.environ["MODULE_UUID"],
        "ip": f"{ip}/{link['supernet'].prefixlen}",
        "rw_network": conf["OVPN_NETWORK"],
        "ca": ca,
        "cert": cert,
    }


def unregister_spoke(rdb, module_id):
    """Remove a node by its current module id, or by the last one known when it is gone."""
    spokes = load_spokes()
    current = current_spokes(rdb)
    uuid = next((u for u, info in current.items() if info["module_id"] == module_id), None)
    if uuid is None:
        return False
    forget_spoke(spokes, uuid)
    return True


def forget_spokes_gone(rdb):
    """Remove the nodes whose instance left the cluster. A move or a restore keeps the uuid in the copy."""
    spokes = load_spokes()
    gone = set(spokes) - set(roadwarrior_instances(rdb)) - {os.environ["MODULE_UUID"]}
    for uuid in gone:
        forget_spoke(spokes, uuid)
    return bool(gone)


def forget_spoke(spokes, uuid):
    spokes.pop(uuid)
    podman_exec("ovpn-pki", "s2s-revoke", uuid, container=S2S_CONTAINER, check=False)
    save_spokes(spokes)
    # The link server reads the new CRL at the next connection: end the current one now
    podman_exec("ovpn-mgmt", "s2s-kill", uuid, container=S2S_CONTAINER, check=False)


def spoke_key_and_csr():
    """Key of the node for the site-to-site link, made once. Only the CSR leaves the node."""
    from cryptography import x509
    from cryptography.hazmat.primitives.asymmetric import ec
    from cryptography.x509.oid import NameOID

    try:
        with open(SPOKE_KEY, "rb") as f:
            key = serialization.load_pem_private_key(f.read(), password=None)
    except FileNotFoundError:
        key = ec.generate_private_key(ec.SECP384R1())
        write_private(SPOKE_KEY, key.private_bytes(
            serialization.Encoding.PEM, serialization.PrivateFormat.TraditionalOpenSSL,
            serialization.NoEncryption()).decode())
    name = x509.Name([x509.NameAttribute(NameOID.COMMON_NAME, os.environ["MODULE_UUID"])])
    csr = x509.CertificateSigningRequestBuilder().subject_name(name).sign(key, hashes.SHA256())
    return csr.public_bytes(serialization.Encoding.PEM).decode()


def csr_name(csr):
    """Common name of a node CSR, or None when the request is unreadable or not signed by its key."""
    from cryptography import x509
    from cryptography.x509.oid import NameOID

    try:
        req = x509.load_pem_x509_csr(csr.encode())
    except ValueError:
        return None
    names = req.subject.get_attributes_for_oid(NameOID.COMMON_NAME)
    if len(names) != 1 or not req.is_signature_valid:
        return None
    return names[0].value


def load_join():
    return load_json(SPOKE_JOIN, {})


def join_is_mine():
    """False when the saved join names another instance: a clone copies the join of its original."""
    from cryptography import x509
    from cryptography.x509.oid import NameOID

    cert = load_join().get("cert")
    if not cert:
        return True
    try:
        names = x509.load_pem_x509_certificate(cert.encode()).subject.get_attributes_for_oid(NameOID.COMMON_NAME)
    except ValueError:
        return False
    return [n.value for n in names] == [os.environ["MODULE_UUID"]]


def forget_join():
    for path in (SPOKE_JOIN, SPOKE_KEY, SPOKE_CERT, SPOKE_CA):
        try:
            os.unlink(path)
        except FileNotFoundError:
            pass


def save_join(join):
    """Keep what the hub gave. It is in the backup: a restored node joins again without the hub."""
    save_json(SPOKE_JOIN, join)


def own_spoke_is_valid(conf=None):
    """True when the spoke of the hub node holds a certificate of the current link CA, valid for 30 days."""
    from cryptography import x509
    conf = conf or settings()
    entry = load_json(SPOKES, {}).get(os.environ["MODULE_UUID"])
    if not entry or entry["ip"] != s2s_networks(conf["OVPN_NETWORK"])["local_ip"]:
        return False
    try:
        with open(SPOKE_CERT, "rb") as f:
            cert = x509.load_pem_x509_certificate(f.read())
        with open(SPOKE_CA, "rb") as f:
            ca = x509.load_pem_x509_certificate(f.read())
        cert.verify_directly_issued_by(ca)
    except (OSError, ValueError, TypeError, InvalidSignature):
        return False
    for _ in range(15):
        current_ca = podman_exec("ovpn-pki", "s2s-ca", container=S2S_CONTAINER, check=False).stdout.strip()
        if current_ca:
            break
        time.sleep(2)
    else:
        # The link server is still starting: a new certificate would only drop a working link
        print("cannot read the link CA, keeping the certificate of this node", file=sys.stderr)
        return True
    if current_ca != ca.public_bytes(serialization.Encoding.PEM).decode().strip():
        return False
    return cert.not_valid_after_utc.timestamp() - time.time() > 30 * 86400


def save_spoke_certs(ca, cert):
    os.makedirs(RUNTIME_DIR, exist_ok=True)
    changed = write_if_changed(SPOKE_CA, ca)
    return write_if_changed(SPOKE_CERT, cert) or changed


def spoke_hub_endpoint(rdb):
    """Address and port of the hub, read again at each start: the hub may move to another node."""
    if mode() == "hub":
        node_id = os.environ["NODE_ID"]
        port = os.environ.get("OVPN_S2S_PORT", "")
    else:
        hub = current_hub(rdb)
        node_id = rdb.hget("cluster/module_node", hub) or ""
        port = rdb.hget(f"module/{hub}/environment", "OVPN_S2S_PORT") or ""
    return node_vpn_ip(rdb, node_id), port


def touch(path):
    open(path, "w").close()


def write_if_changed(path, text, marker=None):
    try:
        with open(path) as f:
            if f.read() == text:
                return False
    except FileNotFoundError:
        pass
    if marker:
        # Before the file: cut in between, the next save would see no change
        touch(marker)
    write_text(path, text)
    return True


def env_text(values):
    return "".join(f"{k}={shlex.quote(v)}\n" for k, v in values.items())


def samba_on_node(rdb, node_id):
    """Return (module_id, realm, ip) of the samba DC of this node, or None."""
    for key in rdb.scan_iter("module/*/environment"):
        module_id = key.split("/")[1]
        env = rdb.hgetall(key)
        # Some samba releases drop the account_provider flag: the DC still publishes its ldap service
        is_dc = "account_provider" in rdb.smembers(f"module/{module_id}/flags") \
            or rdb.hget(f"module/{module_id}/srv/tcp/ldap", "schema") == "ad"
        if env.get("NODE_ID") == str(node_id) and env.get("REALM") and env.get("IPADDRESS") and is_dc:
            return module_id, env["REALM"].lower(), env["IPADDRESS"]
    return None


def is_route_of(instance, module_id):
    """Traefik names the routes of a module after it: the module id, or the module id and a suffix."""
    return bool(module_id) and (instance == module_id or instance.startswith(module_id + "_"))


def run_local_task(agent_id, action, data=None):
    """Run a task through the leader, or return None when it cannot answer.

    The units call this at start: a node that boots while the leader is down must still start.
    """
    try:
        response = agent.tasks.run(agent_id=agent_id, action=action, data=data or {},
                                   extra={"isNotificationHidden": True}, retry_attempts=2)
    except Exception as ex:
        log(agent.SD_WARNING + f"cannot run {action} on {agent_id}: {ex}")
        return None
    if response["exit_code"] != 0:
        log(agent.SD_WARNING + f"{action} on {agent_id} failed: {response.get('error', '')}")
        return None
    return response["output"]


def traefik_hosts(rdb, node_id, skip_module=""):
    traefik = rdb.get(f"node/{node_id}/default_instance/traefik")
    if not traefik:
        return []
    # The hosts set keeps the name of a route moved to another node: ask Traefik for its real routes
    routes = run_local_task(f"module/{traefik}", "list-routes", {"expand_list": True})
    if isinstance(routes, list):
        return sorted({route["host"] for route in routes
                       if route.get("host") and not is_route_of(route.get("instance", ""), skip_module)})
    log(agent.SD_WARNING + f"using the hosts set of {traefik}")
    return sorted(rdb.smembers(f"module/{traefik}/hosts"))


def firewall_ports(expose_samba):
    ports = list(BASE_PORTS)
    if expose_samba:
        ports += [p for p in SAMBA_PORTS if p not in ports]
    return ports


def is_ssh(port):
    """True when sshd answers on this port of the node: it greets every client first."""
    try:
        with socket.create_connection(("127.0.0.1", int(port)), timeout=1) as sock:
            return sock.recv(8).startswith(b"SSH-")
    except (OSError, ValueError):
        return False


def ssh_ports():
    """Ports where sshd listens, among the ports the node firewall opens. 22/tcp when none answers."""
    status = run_local_task(f"node/{os.environ['NODE_ID']}", "get-firewall-status")
    candidates = ["22/tcp"]
    if isinstance(status, dict):
        # An admin who moves sshd opens the new port in the ssh service or as a plain port
        for service in status.get("services", []):
            if service.get("name") == "ssh":
                candidates += service.get("ports", [])
        candidates += status.get("ports", [])
    ports = []
    for item in dict.fromkeys(candidates):
        port, _, protocol = item.partition("/")
        if protocol == "tcp" and port.isdigit() and is_ssh(port):
            ports.append(item)
    if not ports:
        log(agent.SD_WARNING + "sshd does not answer on any open port, using 22/tcp")
        return ["22/tcp"]
    return ports


def zone_rules(expose_ssh, ports):
    """Rich rules of the tun zone: SSH of the node, open or closed to the VPN users."""
    target = "accept" if expose_ssh else "reject"
    rules = []
    for item in ports:
        port, protocol = item.split("/")
        rules.append(f"rule family=ipv4 source address={users_network()} port port={port} protocol={protocol} {target}")
    return rules


def write_text(path, text):
    # The containers read these files at any time: never let them see a half written one
    tmp = f"{path}.{os.getpid()}.tmp"
    with open(tmp, "w") as f:
        f.write(text)
    os.replace(tmp, path)


def vpn_domains(hosts, vpn_host):
    """Domains the clients send to the VPN resolver, for the given host names.

    The parent domain of the node groups the apps under one domain, so a new app needs no
    new push. A domain that would also catch the VPN host is never pushed: a reconnect must
    resolve the server outside the tunnel. Host names outside the node domain go one by one,
    which also keeps a public suffix like co.uk out of the list.
    """
    node = socket.getfqdn().lower()
    base = node.split(".", 1)[1] if node.count(".") >= 2 else ""

    def catches_vpn_host(domain):
        return vpn_host == domain or vpn_host.endswith("." + domain)

    domains = set()
    for host in hosts:
        if base and host.endswith("." + base) and not catches_vpn_host(base):
            domains.add(base)
        elif catches_vpn_host(host):
            log(agent.SD_WARNING + f"{host} is not resolved through the VPN: it would catch the VPN host {vpn_host}")
        else:
            domains.add(host)
    return domains


def write_runtime(rdb=None, skip_module=""):
    """Write the files read by the containers of the mode.

    skip_module is a module just removed: Traefik may still list its routes for a moment.
    Return the set of units that must restart to apply the change.
    """
    # disabled.json comes from accounts.json: read and write them under the same lock as the actions
    lock_state()
    rdb = rdb or agent.redis_connect(use_replica=True)
    os.makedirs(RUNTIME_DIR, exist_ok=True)
    changed = set()
    if mode() == "spoke":
        join = load_join()
        if join and save_spoke_certs(join["ca"], join["cert"]):
            changed.add("openvpn-spoke.service")
    remote, port = spoke_hub_endpoint(rdb)
    if write_if_changed(SPOKE_ENV, env_text({
        "OVPN_TUN": os.environ["OVPN_TUN"],
        "SPOKE_REMOTE": remote,
        "SPOKE_PORT": port,
    })):
        changed.add("openvpn-spoke.service")
    if mode() == "hub":
        changed |= write_server_runtime(rdb, skip_module)
    return changed


def node_names(rdb, node_id, vpn_host, skip_module=""):
    """Names of the HTTP routes of a node. The VPN host stays out, or a reconnect would look for it in the tunnel."""
    return {h.lower() for h in traefik_hosts(rdb, node_id, skip_module) if "." in h} - {vpn_host}


def write_server_runtime(rdb, skip_module=""):
    """Files of the user server, of the resolver and of the site-to-site server."""
    conf = settings()
    net, server_ip = network_parts(conf["OVPN_NETWORK"])
    vpn_host = conf["OVPN_HOST"].lower()
    link = s2s_networks(conf["OVPN_NETWORK"])
    spokes = current_spokes(rdb)
    # The node name serves cluster-admin and path routes: it must enter the tunnel too
    own_names = node_names(rdb, os.environ["NODE_ID"], vpn_host, skip_module) | ({socket.getfqdn().lower()} - {vpn_host} if "." in socket.getfqdn() else set())
    # Each name answers with the address of the node that serves it, the hub node first
    addresses = {host: link["local_ip"] for host in own_names}
    dcs_by_spoke = {}
    for spoke_id, info in sorted(spokes.items()):
        if spoke_id != os.environ["MODULE_UUID"]:
            for host in node_names(rdb, info["node_id"], vpn_host, skip_module):
                addresses.setdefault(host, info["ip"])
        samba = samba_on_node(rdb, info["node_id"]) if info["expose_samba"] else None
        if samba:
            dcs_by_spoke[spoke_id] = samba
    dcs = list(dcs_by_spoke.values())
    changed = write_s2s_runtime(link, spokes, dcs_by_spoke)

    hosts = sorted(addresses)
    domains = vpn_domains(hosts, vpn_host)
    push_routes = [f"{link['s2s'].network_address}/{link['s2s'].netmask}"]
    for _, realm, ip in dcs:
        push_routes.append(f"{ip}/255.255.255.255")
        domains.add(realm)
    full_tunnel = is_true(conf["OVPN_FULL_TUNNEL"])
    lan = lan_networks(conf)
    # The routes stay while the LAN is closed: a change of the pushed options drops NetworkManager routes
    save_json(PUSH_JSON, {"dns_server": server_ip, "routes": push_routes, "domains": sorted(domains),
                          "full_tunnel": full_tunnel, "lan_routes": lan, "hub_addresses": hub_addresses(vpn_host)})
    cluster_net = rdb.get("cluster/network") or ""
    vpn_nets = [net, link["s2s"]] + ([ipaddress.ip_network(cluster_net, strict=False)] if cluster_net else [])
    blockers = lan_blockers(spokes) if lan else []
    if blockers:
        log(agent.SD_WARNING + "the LAN stays closed, these nodes did not publish their addresses: " + " ".join(blockers))
    write_if_changed(FIREWALL_ENV, env_text({
        "FW_NODE_ADDRS": " ".join(firewall_node_addrs(node_addresses(vpn_nets), lan, spokes, dcs)),
        "FW_CLUSTER_NETWORK": cluster_net,
        "FW_VPN_NETWORK": net.with_prefixlen,
        "FW_LAN_NETWORKS": "" if blockers else " ".join(lan),
        "FW_DC_TCP_PORTS": " ".join(p.split("/")[0] for p in SAMBA_PORTS if p.endswith("/tcp")),
        "FW_DC_UDP_PORTS": " ".join(p.split("/")[0] for p in SAMBA_PORTS if p.endswith("/udp")),
    }))

    server_env = {
        "OVPN_TUN": HUB_RW_TUN,
        "OVPN_NETWORK": str(net.network_address),
        "OVPN_NETMASK": str(net.netmask),
        "OVPN_SERVER_IP": server_ip,
        "OVPN_PORT": conf["OVPN_PORT"],
        "OVPN_REMOTE": conf["OVPN_HOST"],
        "OVPN_CA_CN": f"{os.environ['MODULE_ID']} {conf['OVPN_HOST']}",
        "AUTH_MODE": conf["OVPN_AUTH_MODE"],
        # Every session must start again to get or drop the default route
        "OVPN_FULL_TUNNEL": str(full_tunnel),
        # A change restarts the user server, so every session starts again under the new rule
        "OVPN_REQUIRE_POST_QUANTUM": str(is_true(conf["OVPN_REQUIRE_POST_QUANTUM"])),
    }
    if write_if_changed(SERVER_ENV, env_text(server_env), marker=RESTART_NEEDED):
        changed.add(SERVER_UNIT)
    write_text(HOSTS, "".join(f"{addresses[host]} {host}\n" for host in hosts))
    dnsmasq = "domain-needed\n"
    for _, realm, ip in dcs:
        # The realm and its SRV records come from the samba DNS
        dnsmasq += f"server=/{realm}/{ip}\n"
    # dnsmasq reads its server lines only when it starts: SIGHUP reloads the hosts file alone
    if write_if_changed(DNSMASQ_CONF, dnsmasq):
        changed.add(DNS_UNIT)

    auth = {"totp_required": is_true(conf["OVPN_TOTP_REQUIRED"])}
    domain = conf["OVPN_USER_DOMAIN"]
    if conf["OVPN_AUTH_MODE"] == "certificate_password" and domain:
        ldap = agent.ldapproxy.Ldapproxy().get_domain(domain)
        if ldap is None:
            log(agent.SD_WARNING + f"user domain {domain} not found: password logins will fail")
        else:
            auth.update({k: ldap[k] for k in ("host", "port", "schema", "base_dn", "bind_dn")})
            if ipaddress.ip_address(socket.gethostbyname(ldap["host"])).is_loopback:
                # The hub has its own network namespace: 127.0.0.1 is not the node there
                auth["host"] = LOCALNODE
            write_private(LDAP_PASSWORD, ldap["bind_password"])
    save_json(AUTH_JSON, auth)
    accounts = load_json(ACCOUNTS, {})
    write_disabled(accounts)
    write_expiry(accounts)
    write_rights(accounts)
    return changed


def firewall_node_addrs(own, lan, spokes, dcs):
    """Addresses the users never reach through the exit: this node, and the other nodes and DCs inside the LAN.

    Empty when the addresses of this node are not known: the exit then stays closed.
    """
    if not own:
        return []
    nets = [ipaddress.ip_network(cidr) for cidr in lan]
    others = [addr for info in spokes.values() for addr in info["node_addrs"]] + [dc[2] for dc in dcs]
    inside = set()
    for addr in others:
        try:
            ip = ipaddress.ip_address(addr)
        except ValueError:
            continue
        if any(ip in lan_net for lan_net in nets):
            inside.add(ip)
    return [str(addr) for addr in sorted({ipaddress.ip_address(a) for a in own} | inside)]


def hub_addresses(vpn_host):
    """Addresses of the server a user at the office reaches: the main address of the node, and the host if it is one."""
    addrs = []
    try:
        # No packet leaves: the kernel only tells the source address of the default route
        out = subprocess.run(["ip", "-j", "-4", "route", "get", "192.0.2.1"], capture_output=True, text=True, check=True).stdout
        src = json.loads(out)[0].get("prefsrc")
        if src:
            addrs.append(src)
    except (OSError, subprocess.CalledProcessError, ValueError, IndexError) as exc:
        log(agent.SD_WARNING + f"cannot read the main address of the node: {exc}")
    try:
        host = str(ipaddress.ip_address(vpn_host))
        if host not in addrs:
            addrs.append(host)
    except ValueError:
        pass
    return addrs


def node_addresses(vpn_nets):
    """IPv4 addresses of the node, sorted, without loopback. Empty if they cannot be read: the hub then closes its exit.

    vpn_nets are the cluster, user and link networks. Their tun and wg0 addresses exist before
    the node gets its own, so a list with none outside them is empty too.
    """
    try:
        ifaces = json.loads(subprocess.run(["ip", "-j", "-4", "addr"], capture_output=True, text=True, check=True).stdout)
    except (OSError, subprocess.CalledProcessError, ValueError) as exc:
        log(agent.SD_WARNING + f"cannot read the addresses of the node: {exc}")
        return []
    # 127.0.0.0/8 is refused by its range already
    addrs = {ipaddress.ip_address(info["local"]) for iface in ifaces for info in iface.get("addr_info", [])
             if "local" in info and not ipaddress.ip_address(info["local"]).is_loopback}
    if not any(all(addr not in vpn_net for vpn_net in vpn_nets) for addr in addrs):
        log(agent.SD_WARNING + "the node has no address of its own yet")
        return []
    return [str(addr) for addr in sorted(addrs)]


def write_s2s_runtime(link, spokes, dcs_by_spoke):
    """Settings of the site-to-site server and one ccd file per node, with its fixed address."""
    os.makedirs(CCD_DIR, exist_ok=True)
    wanted = {}
    for spoke_id, info in spokes.items():
        ccd = f"ifconfig-push {info['ip']} {link['s2s'].netmask}\n"
        if spoke_id in dcs_by_spoke:
            # The DC of this node answers on its own address: the hub routes it into this node
            ccd += f"iroute {dcs_by_spoke[spoke_id][2]} 255.255.255.255\n"
        wanted[spoke_id] = ccd
    for name in os.listdir(CCD_DIR):
        if name not in wanted:
            os.unlink(os.path.join(CCD_DIR, name))
    for name, text in wanted.items():
        write_if_changed(os.path.join(CCD_DIR, name), text)
    s2s_env = {
        "RW_TUN": HUB_RW_TUN,
        "S2S_TUN": HUB_S2S_TUN,
        "S2S_NETWORK": str(link["s2s"].network_address),
        "S2S_NETMASK": str(link["s2s"].netmask),
        "S2S_PORT": os.environ.get("OVPN_S2S_PORT", ""),
        "S2S_ROUTES": " ".join(f"{dc[2]}/255.255.255.255" for dc in dcs_by_spoke.values()),
    }
    return {"openvpn-s2s.service"} if write_if_changed(S2S_ENV, env_text(s2s_env)) else set()


def apply_runtime(changed, strict=False):
    """Restart what must restart, and let the resolver read its lists again.

    The user server never restarts here: the admin may be connected through it. Its routes and
    domains apply at the next session. A change of server.env leaves RESTART_NEEDED for the next save.
    With strict, a failed reload of the rules ends the process: a save must not look done.
    """
    # A unit writes the runtime files before it starts: it would wait for our lock forever
    unlock_state()
    for unit in sorted(changed - {SERVER_UNIT}):
        subprocess.run(["systemctl", "--user", "try-restart", unit], check=False)
    if mode() == "hub":
        subprocess.run(["systemctl", "--user", "reload", DNS_UNIT], check=False)
        # Always reload: a start of openvpn-spoke may have written firewall.env before the pod read it
        if server_running() and podman_exec("ovpn-firewall", check=False).returncode != 0:
            status = firewall_status()
            message = ("cannot reload the forward rules of the hub pod. The old rules may still be loaded, so a removed "
                       f"network may still be open: loaded now, Internet {status['exit']}, LAN {status['lan']}. "
                       "Read the ovpn-firewall error above, then save the settings again")
            if strict:
                log(agent.SD_ERR + message)
                sys.exit(1)
            log(agent.SD_WARNING + message)


def podman_exec(*args, check=True, input=None, container=CONTAINER):
    cmd = ["podman", "exec"] + (["-i"] if input is not None else []) + [container, *args]
    proc = subprocess.run(cmd, capture_output=True, text=True, input=input)
    if proc.stderr:
        log(proc.stderr.rstrip())
    if check and proc.returncode != 0:
        raise RuntimeError(f"{' '.join(args)} failed with exit code {proc.returncode}")
    return proc


def close_sessions(name):
    """Disconnect the sessions of an account. None if it has none, False if one may still be open."""
    proc = podman_exec("ovpn-mgmt", "kill", name, check=False)
    # It also exits 1 for an account with no session: only the message tells them apart
    if f"common name '{name}' not found" in proc.stderr:
        return None
    return proc.returncode == 0


def server_running():
    return subprocess.run(["systemctl", "--user", "-q", "is-active", SERVER_UNIT]).returncode == 0


def firewall_status(conf=None, blockers=()):
    """{"exit": state, "lan": state} of the hub pod, each "open", "closed" or "unknown"."""
    conf = conf or settings()
    wanted = []
    if is_true(conf["OVPN_FULL_TUNNEL"]):
        wanted.append("exit")
    if lan_networks(conf) and not blockers:
        wanted.append("lan")
    status = {"exit": "unknown", "lan": "unknown"}
    if not server_running():
        return status
    for attempt in range(2):
        if attempt:
            # The base rules and the exit load one after the other: a read in between sees it closed
            time.sleep(1)
        proc = podman_exec("ovpn-firewall", "status", check=False)
        try:
            read = json.loads(proc.stdout) if proc.returncode == 0 else {}
        except ValueError:
            read = {}
        status = {part: read.get(part) if read.get(part) in ("open", "closed") else "unknown" for part in status}
        if all(status[part] != "closed" for part in wanted):
            break
    return status


def exit_state(conf=None, status=None):
    """State of the Internet exit of the users, as loaded: "off", "open", "closed" or "unknown".

    With full_tunnel off it is "open" while the rules still accept the Internet, after a failed reload.
    """
    conf = conf or settings()
    if mode() != "hub" or not is_configured():
        return "off"
    state = (status or firewall_status(conf))["exit"]
    if not is_true(conf["OVPN_FULL_TUNNEL"]):
        return "open" if state == "open" else "off"
    return state


def lan_state(conf=None, blockers=(), status=None):
    """State of the LAN access of the users, as loaded: "off", "open", "closed" or "unknown".

    With the access off or an empty list it is "open" while the rules still accept a network, after a failed reload.
    """
    conf = conf or settings()
    if mode() != "hub" or not is_configured():
        return "off"
    state = (status or firewall_status(conf, blockers))["lan"]
    if not lan_networks(conf):
        return "open" if state == "open" else "off"
    if blockers and state != "open":
        return "closed"
    return state


def pki_list():
    """Return {name: {"status": "valid"|"revoked"|"expired", "expires": "YYMMDDhhmmssZ"}} for the client certificates."""
    states = {"V": "valid", "R": "revoked", "E": "expired"}
    certs = {}
    for line in podman_exec("ovpn-pki", "list").stdout.splitlines():
        name, status, expiry = line.split(" ", 2)
        # A name revoked then issued again keeps one line per certificate: the last one wins
        certs[name] = {"status": states.get(status, status), "expires": expiry}
    return certs


_state_lock = None


def lock_state():
    """Serialize the actions that read then write accounts.json and totp.json.

    The lock lasts until the process exits, so a whole read, change and write sequence
    runs alone. Without it, two tasks at once could each overwrite the other's change.
    """
    global _state_lock
    if _state_lock is None:
        _state_lock = open("state.lock", "w")
        fcntl.flock(_state_lock, fcntl.LOCK_EX)


def unlock_state():
    global _state_lock
    if _state_lock is not None:
        _state_lock.close()
        _state_lock = None


def load_accounts():
    lock_state()
    return load_json(ACCOUNTS, {})


def save_accounts(accounts):
    save_json(ACCOUNTS, accounts)
    write_disabled(accounts)
    write_expiry(accounts)
    write_rights(accounts)


def require_enabled_account(name):
    """End the action unless the account exists and is enabled"""
    account = load_accounts().get(name)
    if account is None:
        fail_validation("name", name, "account_not_found")
    if account.get("disabled"):
        fail_validation("name", name, "account_disabled")


def write_disabled(accounts):
    os.makedirs(RUNTIME_DIR, exist_ok=True)
    save_json(DISABLED, sorted(name for name, info in accounts.items() if info.get("disabled")))


def end_time(expires_at):
    """Seconds since 1970 of an expires_at value. Raise ValueError if it is not one."""
    # strptime, not fromisoformat: the Python of older nodes does not read the Z
    if not re.fullmatch(r"[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z", expires_at):
        raise ValueError(f"not a time like 2027-01-01T00:00:00Z: {expires_at!r}")
    return int(datetime.strptime(expires_at, EXPIRES_AT_FORMAT).replace(tzinfo=timezone.utc).timestamp())


def write_expiry(accounts):
    ends = {}
    for name, info in accounts.items():
        if info.get("expires_at"):
            try:
                ends[name] = end_time(info["expires_at"])
            except (TypeError, ValueError) as exc:
                # 0 is already past: a value nobody can read must not open the account for good
                ends[name] = 0
                log(agent.SD_ERR + f"account {name}: bad expires_at in {ACCOUNTS}, the account is refused: {exc}")
    os.makedirs(RUNTIME_DIR, exist_ok=True)
    save_json(EXPIRY, ends)


def account_rights(info):
    """Saved rights of an account, and the keys with a value that is neither true nor false."""
    rights = {}
    bad = []
    for key in RIGHT_KEYS:
        value = info.get(key, True)
        rights[key] = value is True
        if value is not True and value is not False:
            bad.append(key)
    return rights, bad


def write_rights(accounts):
    rights = {}
    for name, info in accounts.items():
        rights[name], bad = account_rights(info)
        for key in bad:
            log(agent.SD_ERR + f"account {name}: bad {key} {info[key]!r} in {ACCOUNTS}, the right is not given")
    os.makedirs(RUNTIME_DIR, exist_ok=True)
    save_json(RIGHTS, rights)


def load_totp():
    lock_state()
    return load_json(TOTP_FILE, {})


def save_totp(data):
    save_json(TOTP_FILE, data, private=True)


def totp_ok(secret, code, name=None):
    # The server image owns the TOTP check, so enrollment and login agree on the same rules.
    # With a name the code is spent: the code typed to confirm cannot open a session.
    proc = podman_exec("ovpn-auth", "totp-check", check=False,
                       input=json.dumps({"secret": secret, "code": code, "name": name}))
    return proc.returncode == 0


def fail_validation(field, value, error):
    agent.set_status("validation-failed")
    json.dump([{"field": field, "parameter": field, "value": value, "error": error}], fp=sys.stdout)
    sys.exit(2)


def check_can_be_spoke():
    """Refuse the spoke role before the hub registers this node, not after."""
    # The other nodes of a hub reach its users: they must not lose them silently
    if mode() == "hub" and any(spoke != os.environ["MODULE_UUID"] for spoke in load_spokes()):
        fail_validation("mode", "spoke", "hub_has_spokes")
    # A spoke has no users: their profiles would stop working
    if load_accounts():
        fail_validation("mode", "spoke", "accounts_exist")


def require_server():
    # The users of a spoke connect to its hub: their accounts live there
    if mode() == "spoke":
        fail_validation("name", "", "spoke_has_no_accounts")
    if not server_running():
        fail_validation("name", "", "server_not_running")


def load_public_key(public_key):
    """Return the RSA key of the browser, or end the action with invalid_public_key.

    Call it before changing any state, so a bad key leaves nothing half done.
    """
    try:
        key = serialization.load_der_public_key(base64.b64decode(public_key))
    except (ValueError, TypeError, UnsupportedAlgorithm):
        fail_validation("public_key", "", "invalid_public_key")
    if not isinstance(key, rsa.RSAPublicKey) or key.key_size < 2048:
        fail_validation("public_key", "", "invalid_public_key")
    return key


# Gzip bytes a sealed result may hold: 7.5 MB gives 10 MB of base64, a size Redis holds safely
SEAL_MAX_GZIP = 7_500_000


class SealTooLarge(Exception):
    pass


def seal(payload, public_key, compress=False):
    """Encrypt payload for the browser that sent public_key (base64 SPKI, RSA-OAEP SHA-256).

    The core keeps task output in Redis for hours: only ciphertext must land there.
    Without public_key, the payload is returned as is: a troubleshooting path for root with api-cli,
    documented in the README because the plain output then stays in Redis.
    With compress, the JSON is gzipped before it is encrypted, and SealTooLarge is raised
    when the gzip is above SEAL_MAX_GZIP. The browser needs the encoding to open it.
    """
    if not public_key:
        return payload
    key = load_public_key(public_key)
    plain = json.dumps(payload).encode()
    if compress:
        plain = gzip.compress(plain, compresslevel=6)
        if len(plain) > SEAL_MAX_GZIP:
            raise SealTooLarge()
    aes_key = AESGCM.generate_key(bit_length=256)
    iv = os.urandom(12)
    data = AESGCM(aes_key).encrypt(iv, plain, None)
    wrapped = key.encrypt(aes_key, padding.OAEP(mgf=padding.MGF1(hashes.SHA256()), algorithm=hashes.SHA256(), label=None))
    sealed = {
        "key": base64.b64encode(wrapped).decode(),
        "iv": base64.b64encode(iv).decode(),
        "data": base64.b64encode(data).decode(),
    }
    if compress:
        sealed["encoding"] = "gzip"
    return {"sealed": sealed}


def udp_port_in_use(port):
    """True if a socket of the node already listens on this UDP port.

    Modules run on the host network or publish their ports on it, so the kernel tables show them all.
    """
    for table in ("/proc/net/udp", "/proc/net/udp6"):
        try:
            with open(table) as f:
                next(f)
                for line in f:
                    local = line.split()[1]
                    if int(local.rsplit(":", 1)[1], 16) == port:
                        return True
        except FileNotFoundError:
            continue
    return False
