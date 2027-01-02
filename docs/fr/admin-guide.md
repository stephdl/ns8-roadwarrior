# Guide de l'administrateur

[English](../admin-guide.md) · **Français** · [Español](../es/admin-guide.md) · [Italiano](../it/admin-guide.md) · [Deutsch](../de/admin-guide.md)

Ce guide s'adresse à l'administrateur NS8 qui exploite le VPN. Les utilisateurs du VPN ont leur
propre [guide de l'utilisateur](user-guide.md). Les développeurs du module disposent de la page
[Fonctionnement du réseau](network.md).

Les exemples utilisent le hub `roadwarrior1` et un second nœud avec `roadwarrior2`.

## Installation

Le module nécessite le core NethServer 8 3.26.0 ou ultérieur, sur Rocky Linux 9 ou Debian 13. Les
cores plus anciens ne peuvent pas donner le périphérique tun à un conteneur rootless sur Debian 13
(NethServer/ns8-core#1422).

```sh
add-module ghcr.io/stephdl/roadwarrior:latest 1
```

La commande renvoie le nom de l'instance, par exemple `roadwarrior1`. Le module télécharge une
seconde image, `ghcr.io/stephdl/roadwarrior-server`, qui exécute OpenVPN et dnsmasq. Une seule
instance peut fonctionner sur un nœud.

## Un hub et ses nœuds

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

Chaque instance est soit un hub, par défaut, soit un nœud d'un hub. Un hub est un VPN à part
entière, avec son port, son réseau, ses comptes et son mode de connexion. Seul, il sert les
applications de son propre nœud. Un nœud d'un hub ajoute son nœud à ce VPN : il n'a pas
d'utilisateurs et n'ouvre aucun port public.

Un cluster peut faire fonctionner un VPN pour tous les nœuds, ou des VPN distincts : d'autres
utilisateurs, un autre domaine utilisateur ou un autre mode de connexion. Sur des VM de test, un
client a atteint environ 300 Mbit/s vers un autre nœud, en HTTP, HTTPS et SMB. Attendez-vous au même
débit pour les applications du nœud hub : leur trafic emprunte le même chemin. Pour construire un
VPN pour plusieurs nœuds :

1. Installez une instance sur chaque nœud qui exécute des applications que vous voulez joindre.
2. Configurez une instance comme hub : hôte, port, réseau et mode de connexion. Faites-le en
   premier : un nœud ne peut rejoindre qu'un hub qui existe.
3. Sur chacun des autres nœuds, ouvrez Paramètres, choisissez **Nœud d'un hub** et sélectionnez
   le hub. Le nœud le rejoint en un seul enregistrement.

La page **Nœuds** du hub liste ses nœuds, ce que chacun partage et l'état de leur lien. Sur un
nœud d'un hub, les pages Comptes, Sessions et Nœuds affichent un bouton qui ouvre la même page sur
le hub.
En ligne de commande :

```sh
api-cli run module/roadwarrior1/list-spokes
api-cli run module/roadwarrior1/remove-spoke --data '{"module_id": "roadwarrior2"}'
```

Pour faire rejoindre un hub à un nœud en ligne de commande, portez la requête du nœud au hub, puis
rapportez la réponse :

```sh
csr=$(api-cli run module/roadwarrior2/request-spoke-certificate | jq .csr)
join=$(api-cli run module/roadwarrior1/add-spoke --data "{\"module_id\": \"roadwarrior2\", \"csr\": $csr}")
api-cli run module/roadwarrior2/configure-module --data "{\"mode\": \"spoke\", \"hub\": \"roadwarrior1\", \"expose_samba\": true, \"join\": $join}"
```

`add-spoke` ne signe qu'une requête faite par cette instance. Une requête portant le nom d'une
autre échoue avec `csr_mismatch`.

## Paramètres

Remplissez la page Paramètres, ou exécutez `configure-module` sur le hub :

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

`host`, `port`, `network` et `auth_mode` sont obligatoires sur un hub. Un nœud d'un hub n'envoie
que `mode`, `hub`, `expose_samba` et `expose_ssh`.

### Champs

Ces champs s'appliquent à un hub et à un nœud d'un hub :

- `mode` : `hub` (par défaut) ou `spoke`, un nœud d'un hub.
- `hub` : avec `spoke`, l'instance du hub que ce nœud rejoint, par exemple `roadwarrior1`.
- `expose_samba` : ouvrir les ports du contrôleur de domaine Samba du nœud, et pousser une route
  vers lui. Voir [Un contrôleur de domaine sur le nœud hub](#un-contrôleur-de-domaine-sur-le-nœud-hub).
- `expose_ssh` : accepter le SSH des utilisateurs du VPN, sur les ports où sshd répond.

Ces champs sont réservés à un hub :

- `host` : nom ou adresse auxquels les clients se connectent. La première fois, la page Paramètres
  propose le FQDN du nœud. Préférez un nom dédié, comme `vpn.example.org` : voir [DNS](#dns).
- `port` : port UDP, de 1024 à 65535. Il doit être libre sur le nœud. Redirigez-le sur votre
  routeur, vers le nœud.
- `network` : réseau IPv4 privé de /16 à /28, comme `10.8.0.0/24`. Le hub prend aussi le réseau
  voisin pour relier les nœuds, ici `10.8.1.0/24`. Cette paire ne doit pas chevaucher le réseau
  du cluster ni un réseau du nœud, et les deux moitiés doivent être privées. Prenez un réseau plus
  grand que le nombre de comptes, pour que chaque compte garde son adresse VPN.
- `auth_mode` : `certificate`, ou `certificate_password` pour vérifier aussi le mot de passe du
  domaine utilisateur.
- `user_domain` : le domaine utilisateur, obligatoire avec `certificate_password`.
- `totp_required` : refuser les comptes sans authentificateur. Nécessite `certificate_password`.
- `full_tunnel`, **Envoyer tout le trafic par le hub** : envoyer tout le trafic des utilisateurs
  vers Internet par le hub. Voir [Tout le trafic par le hub](#tout-le-trafic-par-le-hub).
- `require_post_quantum`, **Exiger l'échange de clés post-quantique** : n'accepter que les
  applications VPN qui le proposent. Désactivé par défaut. Voir [Exiger l'échange de clés
  post-quantique](#exiger-léchange-de-clés-post-quantique).
- `lan_access`, **Ouvrir le réseau local du hub au VPN** : ouvrir les réseaux de `lan_networks`
  aux utilisateurs. Voir [Réseaux derrière le hub](#réseaux-derrière-le-hub).
- `lan_networks`, **Réseaux ou adresses à ouvrir** : les réseaux privés derrière le nœud hub,
  comme `["192.168.1.0/24"]`. Une adresse seule est enregistrée en /32. Vide par défaut.

Quand une requête omet un champ, `full_tunnel`, `require_post_quantum`, `lan_access` et
`lan_networks` conservent leur valeur enregistrée. `totp_required`, `expose_samba` et `expose_ssh`
passent à false.

Ce que les utilisateurs du VPN atteignent :

```mermaid
flowchart LR
    U["VPN user"] --> H["hub"]
    H --> N["nodes of the hub<br/>web apps"]
    H -. "with expose_samba" .-> S["Samba domain controllers"]
    H -. "with expose_ssh" .-> SSH["SSH of the nodes"]
    H -. "with lan_access" .-> L["LAN behind the hub node"]
    H -. "with full_tunnel" .-> I["Internet"]
```

Les ports ouverts sur un nœud :

| Port | Ouvert |
| --- | --- |
| 80/tcp, 443/tcp | toujours, Traefik |
| 53/tcp, 53/udp | toujours, le résolveur |
| Ports Samba, NTP 123/udp | avec `expose_samba` |
| SSH | avec `expose_ssh`, sinon rejeté |

Le port SSH est celui où sshd répond parmi les ports que le pare-feu du nœud ouvre. Le module le
vérifie à chaque enregistrement : après avoir déplacé sshd, enregistrez à nouveau les paramètres.

### Exiger l'échange de clés post-quantique

Par défaut, les utilisateurs se connectent avec le meilleur échange de clés que leur application
connaît. Une application récente utilise `X25519MLKEM768`, qu'un futur ordinateur quantique ne
peut pas casser. Une application plus ancienne utilise `X25519`, et son trafic, s'il est
enregistré aujourd'hui, pourrait être lu plus tard.

Avec **Exiger l'échange de clés post-quantique** activé, dans la section **Sécurité de la
connexion** de la page Paramètres, le serveur des utilisateurs refuse une application qui ne
propose pas `X25519MLKEM768` ou qui est limitée à TLS 1.2. C'est le cas des applications
construites avec une version d'OpenSSL antérieure à la 3.5, comme celles de Debian 12 ou d'Ubuntu
24.04. L'application refusée affiche au mieux `TLS handshake failed`. Prévenez donc les
utilisateurs avant de l'activer.

Avant le changement, listez les connexions qui seraient coupées. Exécutez cette commande sur le
nœud hub :

```sh
journalctl -t ovpn-server -g "key agreement" | grep -v "key agreement: X25519MLKEM768"
```

Après le changement, cherchez les clients refusés. Ils ne terminent jamais la négociation. La
première commande ne les montre donc pas :

```sh
journalctl -t ovpn-server -g "no suitable key share|no shared cipher"
```

`no suitable key share` désigne une application limitée à X25519, `no shared cipher` une
application limitée à TLS 1.2.

Modifier l'interrupteur redémarre le hub : toutes les sessions et le lien des nœuds tombent une
fois, puis reviennent, sauf les applications plus anciennes. Les utilisateurs gardent leur profil.
Le désactiver permet à toutes les applications de se reconnecter. Le lien des nœuds exige toujours
l'échange post-quantique, avec ou sans cet interrupteur.

### Un contrôleur de domaine sur le nœud hub

Un contrôleur de domaine peut fonctionner sur le même nœud que le hub, même sur l'adresse
principale du nœud. Avec `expose_samba` activé, les utilisateurs l'atteignent par le VPN, et il
voit leur adresse VPN. Enregistrez à nouveau les paramètres du hub après avoir ajouté un contrôleur
de domaine ou changé son adresse.

Ce que son adresse ouvre dépend de l'endroit où il se trouve :

- Sur la carte principale du nœud, adresse principale ou seconde adresse : seulement les ports
  Samba et le ping. SSH, cluster-admin sur 80 et 443, 9090 et 9100 restent fermés, même avec
  `expose_ssh` activé.
- Sur une autre carte, ou sur un autre nœud : les ports du tableau ci-dessus. 80 et 443 sont
  ouverts, cluster-admin compris, et SSH avec `expose_ssh` activé. 9090 et 9100 restent fermés.

Le VPN prend le trafic vers l'adresse d'un contrôleur de domaine partagé, souvent l'adresse LAN de
son nœud. SSH vers cette adresse échoue alors, sauf dans le second cas avec `expose_ssh` activé. SSH
vers l'adresse publique du nœud continue de fonctionner.

Un utilisateur au bureau, sur un réseau privé, ne reçoit pas de route vers le contrôleur de domaine
quand celui-ci est aussi l'adresse du serveur. L'ordinateur le joint directement par le LAN, et le
realm est toujours résolu par le VPN.

Si le routeur du bureau masque la source des connexions qu'il redirige d'Internet vers le hub,
chaque utilisateur ressemble à un utilisateur du bureau. Les utilisateurs à l'extérieur
n'atteignent alors pas ce contrôleur de domaine.

### Tout le trafic par le hub

Avec `full_tunnel` activé, les utilisateurs accèdent à Internet par le hub, avec l'adresse publique
du nœud hub. Gardez à l'esprit :

- Aucun port n'est filtré vers Internet. Le spam ou une attaque depuis un portable infecté sort
  avec l'adresse de votre nœud.
- Le LAN derrière le nœud hub reste fermé, sauf si vous [l'ouvrez](#réseaux-derrière-le-hub).
- Les clients refusent IPv6 : un site uniquement en IPv6 ne s'ouvre pas, un site qui a les deux
  s'ouvre en IPv4.
- Les requêtes DNS vont au résolveur du hub. Les clients Windows reçoivent aussi
  `block-outside-dns`. La commande `openvpn` sous Linux demande une option de plus, indiquée dans
  le [guide de l'utilisateur](user-guide.md#linux-avec-la-commande-openvpn).

Un changement de ce paramètre ferme une fois toutes les sessions VPN, faites-le donc quand personne
n'est connecté. Demandez aux utilisateurs de faire ceci chaque fois que vous l'activez ou le
désactivez :

- Tout le monde : télécharger un nouveau profil. Avec le paramètre activé, le client revient alors
  de lui-même après une longue coupure. Avec le paramètre désactivé, le client suit le hub si son
  adresse change.
- Avec NetworkManager : modifier `never-default`, puis désactiver et réactiver le VPN. D'ici là,
  le VPN s'affiche comme connecté, mais le trafic sort en dehors, ou Internet est perdu. Le
  [guide de l'utilisateur](user-guide.md#linux-avec-networkmanager) donne les commandes.
- Avec la commande `openvpn` : quand le paramètre est activé, ajouter l'option DNS du guide de
  l'utilisateur. La commande se reconnecte d'elle-même. Sur un système Linux où IPv6 est
  désactivé, elle s'arrête avec `Linux can't add IPv6 to interface tun0` jusqu'à ce que
  l'utilisateur ajoute l'option du
  [guide de l'utilisateur](user-guide.md#linux-avec-la-commande-openvpn).

`get-configuration` renvoie `exit_state`, lu à partir des règles chargées :

| `exit_state` | Signification |
| --- | --- |
| `off` | `full_tunnel` est désactivé, ou l'instance est un nœud d'un hub |
| `open` | les utilisateurs accèdent à Internet par le hub |
| `closed` | le hub n'a pas pu charger ses règles. Les utilisateurs atteignent les nœuds, pas Internet |
| `unknown` | le serveur est arrêté, ou ses règles ne sont pas encore chargées |

Quand la valeur est `closed`, la page Paramètres affiche une erreur. Lisez les journaux du module,
puis enregistrez à nouveau les paramètres ou désactivez l'option.

### Réseaux derrière le hub

Activez `lan_access` et listez dans `lan_networks` les réseaux que les utilisateurs peuvent
atteindre, comme celui d'une imprimante ou d'un NAS. Cela fonctionne avec `full_tunnel` activé ou
désactivé, et sur une seconde carte réseau du nœud. La sortie Internet n'en a pas besoin.

Avant de remplir la liste, mettez à jour l'instance de chaque nœud de ce hub. Chaque nœud publie
les adresses de sa machine, pour que le hub puisse les refuser. Tant qu'un nœud ne les a pas
publiées, le LAN reste fermé pour tout le monde. La sortie Internet et les nœuds restent ouverts.

Choisissez les réseaux :

- Listez les plus petits réseaux dont vous avez besoin, jusqu'à une seule adresse. Le routeur d'un
  réseau listé est aussi accessible, avec sa page d'administration.
- Un utilisateur dont le réseau domestique utilise les mêmes adresses qu'un réseau listé n'atteint
  que l'un des deux. Préférez un réseau de bureau que les domiciles utilisent rarement, pas
  `192.168.0.0/24` ni `192.168.1.0/24`.
- Sous la liste, la page Paramètres affiche un bouton pour chaque réseau privé des cartes du nœud
  hub qui n'est pas encore listé. Un clic l'ajoute, et rien n'est enregistré tant que vous
  n'enregistrez pas. Un nœud dans un conteneur n'a pas de carte propre. Il n'a donc pas de
  bouton : saisissez le réseau.
- Sur un serveur loué, le réseau d'un bouton peut appartenir à l'hébergeur et à d'autres clients.
  Ajoutez-le seulement si vos propres appareils s'y trouvent.

Ce que les utilisateurs atteignent :

- Les appareils voient l'adresse du nœud hub, pas l'adresse VPN de l'utilisateur. Ils ne peuvent
  pas distinguer les utilisateurs.
- Le nœud hub et chaque nœud de ce hub restent fermés à travers le LAN, sur tous les ports. Les
  utilisateurs les atteignent par le VPN. Une adresse ajoutée plus tard à un nœud n'est refusée
  qu'après le redémarrage de l'unité VPN de ce nœud, ou après l'enregistrement du nœud ou du hub.
- Un nœud du cluster qui n'est pas un nœud de ce hub est joint comme n'importe quel ordinateur du
  LAN, SSH compris. Faites-en un nœud de ce hub, ou laissez son réseau hors de la liste.
- Un utilisateur au bureau, sur un réseau listé, ne reçoit pas de route vers ce réseau :
  l'ordinateur le joint directement. Il en va de même pour un utilisateur d'un autre réseau privé
  du bureau quand l'adresse du serveur est dans un réseau listé. Les journaux du module nomment le
  compte et la route laissée de côté. Si le routeur du bureau masque la source des connexions qu'il
  redirige d'Internet vers le hub, chaque utilisateur ressemble à un utilisateur du bureau et ne
  reçoit pas de route vers ce réseau.
- Un nom du LAN ne fonctionne que si le nœud hub le résout. Avec `full_tunnel` désactivé, les
  utilisateurs n'envoient au hub que les domaines des applications : un nom du LAN sous le domaine
  parent du nœud fonctionne, un nom comme `printer.lan` non. Utilisez l'adresse IP. Avec
  `full_tunnel` activé, tous les noms que le nœud résout fonctionnent.

Quand vous modifiez la liste, les utilisateurs restent connectés :

- Un réseau retiré est fermé aussitôt, connexions ouvertes comprises, même pour un appareil qui
  continue d'émettre, comme une caméra.
- Un nouveau réseau arrive à la prochaine connexion de chaque utilisateur.
- Demandez aux utilisateurs de NetworkManager de désactiver et réactiver le VPN. Sinon ils perdent
  leurs routes VPN à la prochaine reconnexion automatique, et leur trafic sort en dehors du VPN. La
  commande `openvpn` ne demande rien.

Quand vous désactivez l'accès, le hub n'a ni route ni règle pour le LAN, et garde la liste pour la
prochaine fois. En ligne de commande :

- `lan_access: true` nécessite une liste, envoyée ou enregistrée, sinon la requête échoue avec
  `lan_networks_required`.
- Une liste envoyée sans `lan_access` est seulement enregistrée quand l'accès a été désactivé avec
  `lan_access: false`. Dans tous les autres cas, elle ouvre aussitôt le LAN, même sur un hub qui n'a
  jamais eu de liste. Envoyez `lan_access: false` avec la liste pour le garder fermé.
- `lan_networks: []` sans `lan_access` ferme le LAN, mais ne désactive pas l'accès : la prochaine
  liste l'ouvre à nouveau.

La mise à jour qui a ajouté `lan_access` l'active pour un hub qui avait déjà une liste. Avant de
revenir à une version qui ne le connaît pas, videz la liste : cette version ouvre une liste
conservée.

#### État du LAN

`get-configuration` renvoie :

- `lan_access` : true quand l'accès est activé et que la liste n'est pas vide.
- `lan_networks` : la liste enregistrée, même quand l'accès est désactivé. Elle n'indique pas que
  le LAN est ouvert.
- `node_networks` : les réseaux des boutons.
- `lan_state` : lu à partir des règles chargées, voir ci-dessous.
- `lan_blocked_by` : les nœuds qui n'ont pas publié leurs adresses. Vide quand l'accès est
  désactivé ou que la liste est vide.

| `lan_state` | Signification | À faire |
| --- | --- | --- |
| `off` | l'accès est désactivé ou la liste est vide, et aucune règle n'accepte un réseau, ou l'instance est un nœud d'un hub | rien |
| `open` | les règles acceptent les réseaux listés | rien. Avec l'accès désactivé ou une liste vide, un enregistrement en échec a laissé les anciennes règles chargées : enregistrez à nouveau |
| `closed` | le hub n'a pas pu charger ses règles, ou `lan_blocked_by` nomme un nœud. Les utilisateurs atteignent les nœuds, pas le LAN | lisez les journaux du module. Mettez à jour l'instance de chaque nœud nommé, ou retirez-le du hub s'il l'a quitté. Enregistrez ensuite à nouveau les paramètres du hub |
| `unknown` | le serveur est arrêté, ou ses règles ne sont pas encore chargées | démarrez le serveur, ou attendez |

Un enregistrement échoue quand le hub ne peut pas recharger ses règles. Les anciennes règles peuvent
alors être encore chargées. Un réseau retiré peut donc être encore ouvert. Le journal indique ce qui
est chargé quand le hub peut le lire, et `lan_state` et `exit_state` aussi : `exit_state` vaut
`open` avec `full_tunnel` désactivé quand les anciennes règles sont encore chargées. Lisez les
journaux du module, puis enregistrez à nouveau.

Un nœud envoie ses adresses au nœud leader. Pendant que le leader est éteint, le hub garde les
anciennes adresses d'un nœud, de sorte qu'une nouvelle adresse répond à travers le LAN. Si un nœud
a changé d'adresse pendant une panne du leader, enregistrez les paramètres du hub après celle-ci.

### Paramètres verrouillés

Tant que des comptes existent, `host`, `port`, `network` et `auth_mode` ne peuvent pas changer.
L'hôte, le port et l'invite de connexion sont écrits dans chaque profil déjà envoyé, et le réseau
dans les listes d'autorisation des routes HTTP. Supprimez tous les comptes pour les modifier.

### Erreurs de validation

| Erreur | Signification |
| --- | --- |
| `invalid_network` | ce n'est pas une adresse réseau |
| `network_not_allowed` | pas en IPv4 privé, ou hors de /16 à /28 |
| `network_overlap` | le réseau ou sa moitié de lien chevauche le réseau du cluster ou un réseau de nœud |
| `link_not_private` | la moitié de lien est publique, comme avec `192.168.0.0/16` |
| `port_in_use` | un autre service utilise le port UDP |
| `host_locked`, `port_locked`, `network_locked`, `auth_mode_locked` | des comptes existent |
| `user_domain_required`, `user_domain_not_found` | mode mot de passe sans domaine valide |
| `totp_needs_password` | `totp_required` en mode certificat |
| `hub_not_found` | le hub n'existe pas |
| `not_joined` | envoyez la réponse de `add-spoke` en tant que `join` |
| `link_overlap` | le réseau de lien du hub chevauche un réseau de ce nœud |
| `accounts_exist` | un nœud d'un hub n'a pas d'utilisateurs : supprimez-les d'abord |
| `hub_has_spokes` | retirez les autres nœuds avant de quitter le rôle de hub ou de changer le réseau |
| `lan_networks_required` | `lan_access` est à true avec une liste vide, ou sans liste envoyée ni enregistrée |
| `invalid_lan_network` | une entrée de `lan_networks` n'est pas un réseau ou une adresse IPv4, ou a des bits d'hôte, comme `192.168.1.5/24` |
| `lan_network_not_private` | une entrée de `lan_networks` est hors de `10.0.0.0/8`, `172.16.0.0/12` et `192.168.0.0/16` |
| `lan_network_overlap` | une entrée de `lan_networks` chevauche le réseau VPN, sa moitié de lien ou le réseau du cluster |
| `too_many_lan_networks` | plus de 20 entrées dans `lan_networks` |

Les erreurs de `lan_networks` donnent l'entrée fautive comme valeur. Le chevauchement n'est
vérifié que lorsque l'accès se retrouve activé : une liste conservée peut chevaucher un nouveau
réseau VPN ou de cluster tant que l'accès est désactivé, et l'activer la vérifie à nouveau. Une
restauration vérifie aussi la liste enregistrée par rapport au cluster quand l'accès est activé :
en cas de chevauchement, le hub reste arrêté jusqu'à ce que vous corrigiez la liste.

L'enregistrement laisse les utilisateurs connectés quand seuls le résolveur ou les routes changent,
par exemple `expose_samba`. Un changement des paramètres du serveur le redémarre et coupe les
sessions.

## Réserver une application aux utilisateurs du VPN

Pour fermer une application web à Internet et la réserver aux utilisateurs du VPN, collez le
réseau VPN, par exemple `10.8.0.0/24`, dans **Restrict access from** (Restreindre l'accès depuis)
de la route HTTP de l'application. Traefik répond alors 403 à tous les autres. Cela fonctionne sur
chaque nœud du hub : le nœud voit l'adresse VPN de l'utilisateur.

## Comptes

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

Les noms respectent `^[A-Za-z0-9][A-Za-z0-9._-]{0,63}$`, et `server` est réservé. En mode mot de
passe, utilisez le nom d'utilisateur du domaine utilisateur : l'identifiant de connexion doit
correspondre au nom du certificat.

`list-accounts` renvoie, pour chaque compte, l'état du certificat, l'état de l'authentificateur,
l'état de la session, l'indicateur de désactivation, la date de création et celle de la dernière
connexion. Il renvoie aussi `expires_at`, vide sans date de fin, `expired`, à true une fois que le
nœud hub l'a dépassée, et les droits enregistrés `allow_internet` et `allow_lan`.

- `remove-account` révoque le certificat et ferme la session.
- `disable-account` ferme la session et refuse toute nouvelle session, dans tous les modes de
  connexion. Le certificat reste valide. `enable-account` rend donc l'accès avec le même profil.
  Un compte désactivé ne peut pas obtenir, confirmer ou réinitialiser un authentificateur, ni
  renouveler son certificat.
- `renew-account` révoque le certificat, en émet un nouveau et ferme la session.
  L'authentificateur et l'historique des connexions sont conservés. L'ancien profil cesse de
  fonctionner. Envoyez donc le nouveau. Utilisez cette action quand un portable est perdu mais que
  le compte doit rester.
- `kill-session` ferme la session ouverte et demande au client de s'arrêter au lieu de se
  reconnecter. Le jeton de session cesse aussi de fonctionner. L'utilisateur saisit donc à nouveau
  le mot de passe et le code. Elle renvoie `no_session` si le compte n'est pas connecté.

Ces quatre actions échouent quand la session ouverte ne peut pas être fermée : elle est peut-être
encore ouverte. `disable-account` et `renew-account` ont enregistré leur changement : exécutez
`kill-session` pour réessayer. `remove-account` a révoqué le certificat mais conserve le compte :
exécutez-la à nouveau.

Les certificats et la liste de révocation durent 10 ans, l'autorité de certification 20 ans. La
page État avertit 90 jours avant l'expiration de l'autorité de certification.

### Date de fin

À partir de sa date de fin, un compte est refusé dans tous les modes de connexion, comme un compte
désactivé. Sans date, il n'y a pas de limite.

```sh
api-cli run module/roadwarrior1/add-account --data '{"name": "john", "expires_at": "2027-01-01T00:00:00Z"}'
api-cli run module/roadwarrior1/set-account-expiry --data '{"name": "john", "expires_at": "2027-07-01T00:00:00Z"}'
api-cli run module/roadwarrior1/set-account-expiry --data '{"name": "john", "expires_at": ""}'
```

- `expires_at` est la première seconde de refus, en UTC, à l'horloge du nœud hub.
- La page Comptes demande le dernier jour d'accès, dans le fuseau horaire du navigateur. Elle
  envoie le minuit qui termine ce jour.
- `set-account-expiry` nécessite les deux champs. Un `expires_at` vide retire la date. Un champ
  absent est une erreur et ne change rien.
- Un autre format de date est refusé avec `invalid_expires_at`, une date présente ou passée avec
  `expires_at_past`. Envoyer la date déjà enregistrée ne fait rien, même si elle est passée,
  sauf après une session qui n'a pas pu être fermée, voir ci-dessous.
- Un compte expiré garde son certificat et son profil : une date ultérieure, ou aucune date, permet
  au même profil de se reconnecter. Pendant qu'il est expiré, vous pouvez toujours l'activer, le
  renouveler, configurer son authentificateur ou télécharger son profil.
- `enable-account` ne modifie pas la date. Un compte désactivé et expiré est refusé comme
  désactivé.

Ce qui arrive à une session ouverte :

- À la date de fin, le serveur ferme la session. Le client semble connecté pendant environ une
  minute encore, mais rien ne passe. Puis il réessaie et est refusé.
- Une date plus proche, ou une première date, ferme aussitôt la session. L'utilisateur se
  reconnecte à la main, avec le mot de passe en mode mot de passe, et reçoit la nouvelle limite.
- Une date ultérieure, ou aucune date, conserve la session. Elle se ferme quand même à l'ancienne
  date, puis le client revient seul en environ une minute.
- Si la session ne peut pas être fermée, `set-account-expiry` échoue et son journal l'indique. La
  date est enregistrée, mais la session peut rester ouverte. Envoyez à nouveau la même date pour
  réessayer.

Une date de fin modifiée à la main dans `accounts.json`, que le module ne peut pas lire, refuse le
compte, avec `account_expired` dans l'historique des connexions. `list-accounts` l'affiche comme
expiré. Définissez une nouvelle date avec `set-account-expiry`.

### Internet et réseau local par compte

`allow_internet` permet à un compte d'accéder à Internet par le hub. `allow_lan` lui permet
d'atteindre les réseaux derrière le hub. Les deux sont activés par défaut.

```sh
api-cli run module/roadwarrior1/add-account --data '{"name": "john", "allow_internet": false}'
api-cli run module/roadwarrior1/set-account-rights --data '{"name": "john", "allow_internet": true, "allow_lan": false}'
```

- `add-account` accepte les deux champs en option. Un champ absent donne le droit.
- `set-account-rights` nécessite les trois champs. Un champ absent est une erreur et ne change
  rien. Un compte inconnu échoue avec `account_not_found`.
- Les paramètres du hub restent les interrupteurs principaux. Un droit ne donne rien tant que
  `full_tunnel` ou `lan_access` est désactivé, mais il est conservé pour quand le paramètre sera
  réactivé. `list-accounts` renvoie les droits enregistrés dans les deux cas.

Ce qu'un changement fait à une session ouverte :

- Un droit retiré ferme aussitôt l'accès et la session de ce compte, même quand le paramètre du
  hub est désactivé. Les autres utilisateurs restent connectés. L'utilisateur se reconnecte à la
  main, avec le mot de passe en mode mot de passe.
- Un droit accordé conserve la session. Il prend effet à la prochaine connexion : l'utilisateur
  désactive puis réactive le VPN.
- Si la session ne peut pas être fermée, `set-account-rights` échoue et son journal l'indique. Les
  droits sont enregistrés. Envoyez à nouveau les mêmes valeurs : la commande ferme la session si le
  compte n'a toujours pas le droit. Sans un tel échec, les mêmes valeurs ne ferment personne, et
  écrivent seulement à nouveau les droits pour le serveur.
- La commande fonctionne aussi avec le serveur arrêté ou encore en démarrage.

Ce que les droits ne couvrent pas :

- Chaque compte atteint toujours les applications web des nœuds, un DC Samba partagé sur ses
  ports, et le SSH d'un nœud qui l'ouvre.
- Le résolveur du hub répond toujours à tous les noms, aussi à un compte sans le droit Internet.
  Un tunnel DNS reste possible.
- Un compte sans le droit Internet garde sa propre connexion Internet. Un `redirect-gateway`
  ajouté à son profil ne fait rien sortir par le hub.
- Avec NetworkManager, cet utilisateur n'a pas du tout Internet tant que la connexion VPN n'est
  pas limitée à ses propres réseaux, comme sur un hub avec `full_tunnel` désactivé. Rien ne fuit.
  Le [guide de l'utilisateur](user-guide.md#linux-avec-networkmanager) donne l'option.

Quand quelque chose ne va pas lors d'une connexion ou dans le fichier, le compte obtient moins
d'accès :

- Si le hub ne peut pas lire ou appliquer les droits lors d'une connexion, le compte n'atteint que
  les nœuds, et le journal du serveur en indique la raison.
- Si le hub ne peut pas dire si l'adresse VPN détient encore un droit de son dernier utilisateur, il
  refuse la connexion avec `error` dans l'historique des connexions.
- Une valeur autre que `true` ou `false`, écrite à la main dans `accounts.json`, ne donne aucun
  droit, et le module la journalise. `set-account-rights` écrit à nouveau une valeur propre.

Un retour à une version qui ne connaît pas les droits rend les deux à chaque compte.

### Profil

Dans la page Comptes, **Télécharger le profil** donne `NAME@HOST.ovpn`.
**Télécharger l'archive ZIP** donne le même profil, les clés en fichiers séparés (`ca.crt`,
`NAME.crt`, `NAME.key`, `tls-crypt.key`) et un second profil, `NAME@HOST-separate-files.ovpn`, qui
pointe vers eux. Utilisez l'archive pour un client qui demande chaque fichier à part, comme les
paramètres réseau de GNOME.

Le profil contient l'autorité de certification, le certificat et la clé du client, et la clé
tls-crypt. Le serveur pousse les routes et les paramètres DNS à chaque connexion, et demande le
code de l'authentificateur quand le compte en a un. Le profil continue donc de fonctionner quand un
authentificateur est configuré plus tard.

En mode certificat, le profil seul donne l'accès. Envoyez-le par un canal sûr, avec le
[guide de l'utilisateur](user-guide.md).

En ligne de commande :

```sh
api-cli run module/roadwarrior1/download-client-config --data '{"name": "john"}'
```

`download-client-config`, `enroll-totp` et `get-login-history` chiffrent leur sortie quand ils
reçoivent une `public_key`, comme l'envoie l'interface. Sans elle, la sortie est en clair. Le core
la conserve dans Redis pendant quelques heures et la réplique sur chaque nœud, avec la clé du
client, le secret TOTP ou l'historique. N'utilisez cette forme que pour le dépannage, en tant que
root.

## Authentificateur (TOTP)

En mode mot de passe, un compte peut aussi demander un code à 6 chiffres issu d'une application
d'authentification.

1. Dans la page Comptes, choisissez **Configurer l'authentificateur** pour le compte, avec
   l'utilisateur à côté de vous ou au téléphone.
2. L'utilisateur scanne le QR code avec une application comme FreeOTP, Aegis ou Google
   Authenticator, ou saisit le secret.
3. Saisissez le code que l'application affiche. L'authentificateur est actif une fois le code
   accepté.

Le secret n'est affiché qu'une fois. Une nouvelle configuration le remplace, et le secret
précédent reste actif jusqu'à la confirmation du nouveau. **Retirer l'authentificateur** le
supprime : l'utilisateur se connecte alors avec le mot de passe seul, ou ne peut plus se connecter
du tout quand `totp_required` est activé.

```sh
api-cli run module/roadwarrior1/enroll-totp --data '{"name": "john"}'
api-cli run module/roadwarrior1/confirm-totp --data '{"name": "john", "code": "123456"}'
api-cli run module/roadwarrior1/reset-totp --data '{"name": "john"}'
```

Les codes utilisent SHA-1, 6 chiffres et des pas de 30 secondes, avec un pas de tolérance de
chaque côté. Un code ne fonctionne qu'une fois. Il n'est consommé que si le mot de passe est
correct.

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

Le défi dure 3 minutes et ne fonctionne qu'une fois : un code erroné renvoie l'utilisateur au mot
de passe. Le jeton de session couvre les renégociations et les reconnexions courtes pendant 12
heures. L'utilisateur n'est donc pas sollicité à nouveau.

## Historique des connexions

La page Comptes affiche l'historique de chaque compte avec un filtre par date, et le télécharge en
JSON, par compte ou pour tous les comptes.

```sh
api-cli run module/roadwarrior1/get-login-history --data '{}'
api-cli run module/roadwarrior1/get-login-history --data '{"name": "john"}'
api-cli run module/roadwarrior1/get-login-history --data '{"name": "john", "from": 1767225600, "to": 1769904000}'
```

La commande renvoie les connexions, les déconnexions et les tentatives refusées, les plus récentes en
premier. Une déconnexion contient la durée de la session et le trafic. Un refus contient une
raison : `wrong_password`, `wrong_code`, `challenge_expired`, `code_reused`, `account_disabled`,
`account_expired`, `totp_not_enrolled`, `certificate_mismatch` ou `error`.

Trois champs facultatifs :

- `from` et `to` : la période, en secondes depuis 1970. Un événement à `from` est renvoyé, un
  événement à `to` ne l'est pas.
- `public_key` : clé SPKI RSA-OAEP en base64. La sortie contient alors uniquement `sealed`, avec
  `encoding` à `gzip` : l'historique est compressé avec gzip, puis chiffré. [Profil](#profil)
  explique pourquoi l'utiliser.

| Erreur | Signification |
| --- | --- |
| `invalid_period` | `from` n'est pas inférieur à `to` |
| `invalid_public_key` | ce n'est pas une clé RSA de 2048 bits ou plus |
| `server_not_running` | une clé a été envoyée alors que le serveur est arrêté. Sans clé, la liste est vide |
| `history_too_large` | le résultat scellé dépasse 7,5 Mo de gzip : choisissez une période plus courte |

Rien n'est coupé en silence : une lecture de l'historique en échec fait aussi échouer l'action.

Le serveur conserve un an d'événements. Sur une instance chargée, quand le fichier dépasse 32 Mo,
seuls les 100000 derniers événements restent.

Le bouton **Télécharger l'historique des connexions** de la page Comptes ouvre une fenêtre pour
choisir la période, les 30 derniers jours par défaut, aujourd'hui compris. Les deux jours sont
inclus en entier, dans le fuseau horaire du navigateur. Effacez une date pour laisser ce côté
ouvert. Si le résultat est trop volumineux, choisissez une période plus courte. Le téléchargement
est chiffré pour le navigateur, et le fichier JSON est en clair.

### Bannir les adresses qui devinent les mots de passe

CrowdSec peut lire les connexions refusées du hub. Sur le nœud du hub, installez le module
CrowdSec et activez la collection `pserranoa/openvpn`. Elle bannit une adresse IPv4 après quelques
refus en peu de temps.

Seuls un mot de passe erroné, un code erroné et un certificat d'un autre utilisateur comptent. Un
compte désactivé ou expiré ne compte pas. Pour voir ces lignes :

```sh
journalctl -t ovpn-server -g "TLS Auth Error: ovpn-auth"
```

La collection compte aussi les paquets envoyés sans la clé du serveur,
`tls-crypt unwrapping failed`. Leur adresse source peut être falsifiée. Ajoutez donc vos adresses
fixes à la liste d'autorisation de CrowdSec. Les utilisateurs derrière une même adresse publique
partagent le même bannissement.

## Sessions

La page **Sessions** liste les sessions ouvertes, s'actualise toutes les 30 secondes et permet d'en
déconnecter une. `get-vpn-status` indique si le serveur fonctionne, et renvoie les sessions ouvertes
et la date d'expiration de l'autorité de certification.

## DNS

Le hub exécute un résolveur sur la première adresse du réseau VPN, par exemple `10.8.0.1`. Il
répond aux noms d'hôte des routes HTTP de chaque nœud du hub avec l'adresse de ce nœud dans le
VPN. Il transmet le realm Samba de chaque contrôleur de domaine partagé à ce contrôleur. Les
autres noms vont au résolveur du nœud hub.

Quand le VPN est connecté, tous les sites hébergés sur ces nœuds s'ouvrent donc à travers le tunnel,
sites publics compris, même avec `full_tunnel` désactivé. Seul l'hôte du serveur VPN est exclu.
Traefik voit l'adresse VPN du client, pas son adresse publique. Quand le VPN est arrêté, les mêmes
noms donnent de nouveau leur adresse habituelle. Voir [le fonctionnement](network.md#dns).

Un nœud du cluster qui n'a pas rejoint le hub n'est pas dans cette liste. Ses sites gardent leur
adresse habituelle, souvent l'adresse publique, et une application réservée au réseau VPN y répond
403. Pour les atteindre à travers le VPN, installez une instance sur ce nœud et choisissez **Nœud
d'un hub**.

Utilisez un nom dédié pour le serveur VPN, comme `vpn.example.org`. Avec `full_tunnel` désactivé,
ce nom n'est jamais résolu à travers le VPN, de sorte qu'un client peut toujours se reconnecter.
S'il s'agit du FQDN du nœud, cluster-admin sur ce nom reste en dehors du tunnel. Avec `full_tunnel`
activé, le client demande tous les noms à travers le VPN, et un profil créé avec ce paramètre
résout le nom du serveur avant de se connecter.

Le DNS fractionné (split DNS) nécessite un client OpenVPN 2.6 ou plus récent. Le serveur exécute
OpenVPN 2.7. Les clients plus anciens se connectent quand même mais peuvent ne pas utiliser le
résolveur du VPN.

## Réserver cluster-admin au VPN

cluster-admin fonctionne sur le nœud leader. À travers le VPN, il répond sur l'adresse de lien de
ce nœud, par exemple `https://10.8.1.2/cluster-admin/` avec le réseau `10.8.0.0/24`. La page
Paramètres du hub affiche cette URL tant que le lien du leader est établi. Elle affiche à la place
un avertissement quand le leader n'est pas un nœud du hub ou que son lien est coupé. La page Nœuds
et `list-spokes` donnent l'adresse de chaque nœud : le leader est celui avec `"leader": true`.

Pour réserver cluster-admin aux utilisateurs du VPN, collez le réseau VPN dans
**Restrict access from** (Restreindre l'accès depuis) de la route HTTP `cluster-admin`. Le
navigateur affiche un avertissement sur le certificat de cette URL : il n'est pas émis pour une
adresse IP.

Quand le VPN est arrêté, cluster-admin répond alors 403 à tout le monde. Gardez un accès SSH au
leader. Pour rouvrir cluster-admin, lisez la route, videz sa liste d'adresses autorisées, et
réécrivez-la :

```sh
api-cli run module/traefik1/get-route --data '{"instance": "cluster-admin"}' |
  jq '.ip_allowlist = []' |
  api-cli run module/traefik1/set-route --data -
```

Remplacez `traefik1`, deux fois, par l'instance Traefik du leader.

## Ordinateurs Windows du domaine

Avec `expose_samba` activé, le VPN ouvre les ports du contrôleur de domaine, NTP compris, et le
realm est résolu à travers le tunnel.

Un ordinateur déjà joint au domaine ouvre la session avec ses identifiants en cache, puis
l'utilisateur connecte le VPN. Kerberos, les partages et les stratégies de groupe fonctionnent à
partir de là, les stratégies à leur prochaine actualisation.

Une ouverture de session par le réseau avant l'ouverture de la session Windows, pour un nouvel
utilisateur ou un mot de passe expiré, nécessite que le VPN soit actif avant que Windows demande le
mot de passe. Seul le mode `certificate` le permet, avec le profil lancé par le service OpenVPN :
il n'y a pas de vérification de mot de passe ni de TOTP pour le VPN.

## Sauvegarde, restauration, clonage et déplacement

La sauvegarde contient :

- les paramètres, avec l'accès aux réseaux derrière le hub et sa liste, activé ou non
- la PKI avec la liste de révocation
- les comptes avec leur date de fin, leurs droits, le secret de leur authentificateur, les codes
  utilisés et leur adresse VPN
- l'historique des connexions
- sur un nœud d'un hub, sa clé de lien et son certificat

Une restauration, un clonage ou un déplacement exécute à nouveau `configure-module` avec les
paramètres enregistrés. Il crée le tun, la zone du pare-feu et, pour un hub, le port public sur le
nœud cible. L'autorité de certification est la même. Les profils déjà envoyés restent donc valides.
Ils fonctionnent à nouveau une fois que le nom d'hôte pointe vers le nouveau nœud. Si l'hôte est une
adresse IP qui ne mène pas au nouveau nœud, supprimez les comptes, changez l'hôte, puis créez à
nouveau les comptes : l'hôte est [verrouillé](#paramètres-verrouillés) tant que des comptes
existent.

Sur le même nœud que l'instance d'origine, la copie ne peut pas prendre le même port et le même
réseau. Elle reste arrêtée et journalise le conflit. Quand l'originale est supprimée, la copie
démarre toute seule : une restauration ou un déplacement avec « remplacer » se termine ainsi. Après
un simple clonage, supprimez l'originale ou modifiez les paramètres de la copie.

Le clone d'un nœud d'un hub ne réutilise pas la jonction de son original : faites-lui rejoindre le
hub à nouveau. Après le clonage d'un hub, les nœuds restent avec l'original : faites-leur rejoindre
le clone si vous les voulez là. Un nœud restauré avant son hub reste arrêté et démarre quand le hub
est configuré.

## Désinstallation

```sh
remove-module --no-preserve roadwarrior1
```

Les profils des utilisateurs d'un hub cessent de fonctionner.

## Dépannage

Un utilisateur ne peut pas se connecter :

- Vérifiez que le port UDP est redirigé vers le nœud, et que `host` se résout en l'adresse
  publique.
- Lisez la raison du refus dans l'historique des connexions du compte.
- Lisez les journaux du module dans l'interface NS8.
- `TLS handshake failed` dans l'application : le réseau bloque peut-être le VPN, ou l'application
  est trop ancienne pour **Exiger l'échange de clés post-quantique**. [Cette
  section](#exiger-léchange-de-clés-post-quantique) donne la commande qui montre les applications
  refusées. Si la commande affiche l'application, l'utilisateur la met à jour, ou vous désactivez
  l'interrupteur. Sinon, examinez d'abord le réseau et le serveur.
- `Linux can't add IPv6 to interface tun0` avec la commande `openvpn` : IPv6 est désactivé sur ce
  système et `full_tunnel` est activé. L'utilisateur ajoute l'option du
  [guide de l'utilisateur](user-guide.md#linux-avec-la-commande-openvpn).

Un utilisateur se connecte mais ne peut pas ouvrir une application :

- Suivez les vérifications du [guide de l'utilisateur](user-guide.md#vérifier-la-connexion).
- Sous Linux avec NetworkManager, vérifiez que la connexion n'utilise le VPN que pour ses propres
  réseaux quand `full_tunnel` est désactivé, et pour tout le trafic quand il est activé.
- Vérifiez que la route de l'application autorise le réseau VPN, ou autorise tout le monde.

Un utilisateur de NetworkManager reste connecté mais quelque chose ne fonctionne pas. Dans les deux
cas, l'utilisateur désactive puis réactive le VPN :

- Le web fonctionne mais pas les applications de l'entreprise : le VPN a perdu ses routes après un
  changement de `full_tunnel` ou des réseaux derrière le hub, et le trafic sort en dehors du VPN.
  Un redémarrage du hub a rarement le même effet, voir
  [Adresses VPN stables](network.md#adresses-vpn-stables).
- Rien ne fonctionne après une longue coupure du hub, pas même le web : le VPN est bloqué. Cela
  arrive avec un nom d'hôte dans le profil.

Un nœud affiche son lien coupé dans la page Nœuds : vérifiez que le hub fonctionne et que le VPN
du cluster fonctionne entre les deux nœuds.

cluster-admin répond 403 : sa route n'autorise que le réseau VPN, et vous êtes en dehors du VPN ou
le VPN est arrêté. Connectez le VPN, ou rouvrez la route par SSH sur le leader avec la commande de
[Réserver cluster-admin au VPN](#réserver-cluster-admin-au-vpn).
