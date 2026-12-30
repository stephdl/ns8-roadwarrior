# Guide de l'administrateur

[English](../admin-guide.md) · **Français** · [Español](../es/admin-guide.md) · [Italiano](../it/admin-guide.md) · [Deutsch](../de/admin-guide.md)

Ce guide s'adresse à l'administrateur NS8 qui exploite le VPN. Les utilisateurs du VPN ont leur
propre [guide de l'utilisateur](user-guide.md). Le trajet des paquets, la connexion et le DNS sont
expliqués dans [fonctionnement du réseau](network.md).

Les exemples utilisent le hub `roadwarrior1` et un second nœud avec `roadwarrior2`.

## Installation

Le module nécessite le core NethServer 8 3.26.0 ou ultérieur. Les cores plus anciens ne peuvent
pas donner le périphérique tun à un conteneur rootless sur Debian 13 (NethServer/ns8-core#1422).
Il fonctionne sur Rocky Linux 9 et Debian 13.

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
utilisateurs, un autre domaine utilisateur ou un autre mode de connexion.

Pour construire un VPN pour plusieurs nœuds :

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

Pour faire rejoindre un nœud en ligne de commande, portez la requête du nœud au hub, puis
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

- `mode` : `hub` (par défaut) ou `spoke`, un nœud d'un hub.
- `hub` : avec `spoke`, l'instance du hub que ce nœud rejoint, par exemple `roadwarrior1`.
- `host` : nom ou adresse auxquels les clients se connectent. La première fois, la page Paramètres
  propose le FQDN du nœud. Préférez un nom dédié, comme `vpn.example.org` : voir [DNS](#dns).
- `port` : port UDP, de 1024 à 65535. Il doit être libre sur le nœud. Redirigez-le sur votre
  routeur, vers le nœud.
- `network` : réseau IPv4 privé de /16 à /28, comme `10.8.0.0/24`. Le hub prend aussi le réseau
  voisin pour relier les nœuds, ici `10.8.1.0/24`. Cette paire ne doit pas chevaucher le réseau
  du cluster ni un réseau du nœud, et les deux moitiés doivent être privées.
- `auth_mode` : `certificate`, ou `certificate_password` pour vérifier aussi le mot de passe du
  domaine utilisateur.
- `user_domain` : le domaine utilisateur, obligatoire avec `certificate_password`.
- `totp_required` : refuser les comptes sans authentificateur. Nécessite `certificate_password`.
- `expose_samba` : ouvrir les ports du contrôleur de domaine Samba du nœud, et pousser une route
  vers lui. Voir [Un contrôleur de domaine sur le nœud hub](#un-contrôleur-de-domaine-sur-le-nœud-hub).
- `expose_ssh` : accepter le SSH des utilisateurs du VPN, sur les ports où sshd répond.
- `full_tunnel` : sur un hub uniquement, envoyer tout le trafic des utilisateurs vers Internet par
  le hub. La page Paramètres l'appelle **Envoyer tout le trafic par le hub**. Une requête sans ce
  champ conserve la valeur enregistrée. Voir
  [Tout le trafic par le hub](#tout-le-trafic-par-le-hub).
- `require_post_quantum` : sur un hub uniquement, n'accepter que les applications VPN qui
  proposent l'échange de clés post-quantique. Désactivé par défaut. La page Paramètres l'appelle
  **Exiger l'échange de clés post-quantique**, dans la section **Sécurité de la connexion**. Une
  requête sans ce champ conserve la valeur enregistrée. Voir
  [Exiger l'échange de clés post-quantique](#exiger-léchange-de-clés-post-quantique).
- `lan_access` : sur un hub uniquement, ouvrir les réseaux de `lan_networks` aux utilisateurs.
  `false` les ferme et conserve la liste. `true` nécessite une liste, envoyée ou enregistrée. Une
  requête sans ce champ conserve la valeur enregistrée. La page Paramètres l'appelle
  **Ouvrir le réseau local du hub au VPN**. Voir
  [Réseaux derrière le hub](#réseaux-derrière-le-hub).
- `lan_networks` : sur un hub uniquement, les réseaux privés derrière le nœud hub que les
  utilisateurs atteignent, comme `["192.168.1.0/24"]`. Une adresse seule est enregistrée en /32.
  Vide par défaut. Une requête sans ce champ conserve la liste enregistrée. La page Paramètres
  l'appelle **Réseaux ou adresses à ouvrir**.

Quand une requête omet un champ : `full_tunnel`, `require_post_quantum`, `lan_access` et `lan_networks`
conservent leur valeur enregistrée.
`totp_required`, `expose_samba` et `expose_ssh` passent à false. `user_domain` est obligatoire avec
`certificate_password` : sans lui, la requête échoue avec `user_domain_required`.

Ce que les utilisateurs du VPN atteignent sur un nœud :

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
peut pas casser. Une application plus ancienne utilise `X25519`, et le trafic enregistré
aujourd'hui pourrait être lu plus tard.

Activez **Exiger l'échange de clés post-quantique**, dans la section **Sécurité de la connexion**
de la page Paramètres. Le serveur des utilisateurs refuse alors deux sortes de clients : une
application qui ne propose pas `X25519MLKEM768`, et une application limitée à TLS 1.2. Les
applications construites avec une version d'OpenSSL antérieure à la 3.5 sont dans ce cas, par
exemple celles de Debian 12 ou d'Ubuntu 24.04. L'application refusée n'affiche aucune raison
utile, au mieux `TLS handshake failed`. Prévenez les utilisateurs avant de l'activer.

Ce changement redémarre le hub. Toutes les sessions et le lien des nœuds tombent une fois, puis
reviennent. Une application plus ancienne ne peut pas revenir. Les utilisateurs gardent leur
profil : n'en envoyez pas de nouveau. Un enregistrement qui ne modifie pas l'interrupteur ne
redémarre rien. Le désactiver permet à toutes les applications de se reconnecter.

Avant de l'activer, listez les connexions qui seraient coupées. Exécutez cette commande sur le
nœud hub :

```sh
journalctl -t ovpn-server -g "key agreement" | grep -v "key agreement: X25519MLKEM768"
```

Les clients refusés ne figurent pas dans sa sortie, car ils ne terminent jamais la négociation.
Cherchez-les après le changement, dans le même journal :

```sh
journalctl -t ovpn-server -g "no suitable key share|no shared cipher"
```

`no suitable key share` désigne une application limitée à X25519. `no shared cipher` désigne une
application limitée à TLS 1.2. Le lien des nœuds exige toujours l'échange post-quantique, avec ou
sans cet interrupteur.

### Un contrôleur de domaine sur le nœud hub

Un contrôleur de domaine peut fonctionner sur le même nœud que le hub, même sur l'adresse
principale du nœud. Avec `expose_samba` activé, les utilisateurs l'atteignent par le VPN, et il
voit leur adresse VPN.

- Un contrôleur de domaine sur une adresse de la carte principale du nœud, l'adresse principale ou
  une seconde : sur cette adresse, seuls les ports Samba et le ping sont ouverts. SSH,
  cluster-admin sur 80 et 443, 9090 et 9100 restent fermés, même avec `expose_ssh` activé.
- Un contrôleur de domaine sur une autre carte du nœud, ou sur un autre nœud : son adresse ouvre
  ce que le tableau ci-dessus liste pour un nœud. 80 et 443 sont ouverts, cluster-admin compris,
  et SSH avec `expose_ssh` activé. 9090 et 9100 restent fermés. C'est comme auparavant.
- Un utilisateur au bureau, sur un réseau privé, ne reçoit pas de route vers le contrôleur de
  domaine quand celui-ci est aussi l'adresse du serveur. L'ordinateur le joint directement par le
  LAN. Le realm est toujours résolu par le VPN.
- Si le routeur du bureau masque la source des connexions qu'il redirige d'Internet vers le hub,
  chaque utilisateur ressemble à un utilisateur du bureau. Les utilisateurs à l'extérieur
  n'atteignent alors pas ce contrôleur de domaine.
- Après avoir ajouté un contrôleur de domaine, ou changé son adresse, enregistrez à nouveau les
  paramètres du hub.

### Tout le trafic par le hub

Avec `full_tunnel` activé, les utilisateurs accèdent à Internet par le hub. Leur trafic sort avec
l'adresse publique du nœud hub. Gardez à l'esprit :

- Un changement de ce paramètre ferme une fois toutes les sessions VPN. Modifiez-le quand
  personne n'est connecté.
  - La commande `openvpn` se reconnecte d'elle-même, sauf sur un système Linux où IPv6 est
    désactivé : elle s'arrête avec `Linux can't add IPv6 to interface tun0` jusqu'à ce que
    l'utilisateur ajoute l'option du [guide de l'utilisateur](user-guide.md).
  - NetworkManager se reconnecte sans ses routes du tunnel. Il s'affiche toujours comme connecté,
    et tout le trafic sort en dehors du VPN jusqu'à ce que l'utilisateur désactive puis réactive
    le VPN.
  - Le même comportement est attendu lors de la mise à jour vers cette version, sur un hub qui a
    déjà le paramètre activé. Non testé.
- Aucun port n'est filtré vers Internet. Le spam ou une attaque depuis un portable infecté sort
  avec l'adresse de votre nœud.
- Les utilisateurs atteignent les nœuds comme avant. Le LAN derrière le nœud hub reste fermé, sauf
  si vous activez `lan_access` avec ses réseaux dans `lan_networks`.
- Les clients refusent IPv6 : un site uniquement en IPv6 ne s'ouvre pas, un site qui a les deux
  s'ouvre en IPv4.
- Les requêtes DNS vont au résolveur du hub. Les clients Windows reçoivent aussi
  `block-outside-dns`. La commande `openvpn` sous Linux demande une option de plus, indiquée dans
  le guide de l'utilisateur.
- Non testé : Windows, macOS, téléphones. NetworkManager, IPv6 compris, n'a pas été testé sur un
  vrai poste de bureau.

Quand vous l'activez ou le désactivez, prévenez les utilisateurs :

- Téléchargez un nouveau profil. Avec le paramètre activé, il contient `preresolve`, ce qui permet
  au client de revenir de lui-même après une longue coupure. Avec le paramètre désactivé, le
  client suit le hub si son adresse change.
- Avec NetworkManager, retirez `never-default` quand le paramètre est activé, remettez-le quand il
  est désactivé. Sinon le trafic sort en dehors du VPN, ou Internet est perdu. Le guide de
  l'utilisateur donne les commandes.
- Avec NetworkManager, désactivez et réactivez le VPN après le changement.

La page Paramètres affiche une erreur quand la sortie est activée mais que ses règles n'ont pas pu
être chargées. `get-configuration` renvoie alors `exit_state` `closed` : les utilisateurs
atteignent les nœuds, pas Internet. Lisez les journaux du module, puis enregistrez à nouveau les
paramètres ou désactivez l'option. Les valeurs sont `off`, `open`, `closed` et `unknown`, voir
[Fonctionnement du réseau](network.md#tout-le-trafic-par-le-hub).

### Réseaux derrière le hub

Activez `lan_access` et listez dans `lan_networks` les réseaux du nœud hub que les utilisateurs
peuvent atteindre, par exemple une imprimante ou un NAS. Cela fonctionne avec `full_tunnel` activé
ou désactivé, et sur une seconde carte réseau du nœud. Pour la seule sortie Internet, laissez
l'accès désactivé.

Avec l'accès désactivé, le hub fonctionne comme avec une liste vide : aucune route, aucune règle.
La liste est conservée, et revient quand l'accès est réactivé. L'accès n'est activé qu'avec une
liste : `true` avec une liste vide, ou sans liste enregistrée, échoue avec
`lan_networks_required`.

Une requête sans `lan_access` conserve la valeur enregistrée. Elle n'ouvre jamais un accès qui a
été désactivé, même quand elle envoie une liste : la liste est enregistrée, et reste fermée.
Envoyez `lan_access: true` pour l'ouvrir. Une requête avec `lan_networks: []` et sans
`lan_access` ferme le LAN, comme avant. Avant ce paramètre, un hub avec une liste était ouvert :
après la mise à jour, l'accès est activé, et un hub sans liste l'a désactivé. Il n'y a rien à
faire.

Sous la liste, la page Paramètres affiche un bouton pour chaque réseau privé des cartes du nœud
hub, quand la liste ne le contient pas encore. Un clic l'ajoute à la liste. Rien n'est enregistré
tant que vous n'enregistrez pas. Sur un serveur loué, ce réseau peut appartenir à l'hébergeur et à
d'autres clients : ajoutez-le seulement si vos propres appareils s'y trouvent. Un nœud dans un
conteneur n'a pas de carte propre. Il n'a donc pas de bouton : saisissez le réseau.

Pour revenir à une version antérieure du module, videz d'abord la liste. Une version antérieure ne
connaît pas le paramètre d'accès. Elle ouvre donc une liste conservée.

- Les appareils voient l'adresse du nœud hub, pas l'adresse VPN de l'utilisateur. Ils ne peuvent
  pas distinguer les utilisateurs.
- Le nœud hub et chaque nœud de ce hub restent fermés à travers le LAN, sur tous les ports. Les
  utilisateurs les atteignent toujours par le VPN, comme avant. Une adresse ajoutée plus tard à un
  nœud n'est refusée qu'après le redémarrage de l'unité VPN de ce nœud, ou après l'enregistrement
  du nœud ou du hub.
- Un nœud du cluster qui n'est pas un nœud de ce hub est joint comme n'importe quel ordinateur du
  LAN, SSH compris. Faites-en un nœud de ce hub, ou laissez son réseau hors de la liste.
- Le routeur d'un réseau listé est aussi accessible, avec sa page d'administration.
- Listez les plus petits réseaux dont vous avez besoin, jusqu'à une seule adresse.
- Un utilisateur dont le réseau domestique utilise les mêmes adresses qu'un réseau listé n'atteint
  que l'un des deux. Préférez un réseau de bureau que les domiciles utilisent rarement, pas
  `192.168.0.0/24` ni `192.168.1.0/24`.
- Un utilisateur au bureau, sur un réseau listé, ne reçoit pas de route vers ce réseau :
  l'ordinateur le joint directement. Il en va de même pour un utilisateur d'un autre réseau privé
  du bureau quand l'adresse du serveur est dans un réseau listé. Les journaux du module nomment le
  compte et la route laissée de côté.
- Si le routeur du bureau masque la source des connexions qu'il redirige d'Internet vers le hub,
  chaque utilisateur ressemble à un utilisateur du bureau et ne reçoit pas de route vers ce
  réseau.
- Un nom du LAN ne fonctionne que si le nœud hub le résout. Avec `full_tunnel` désactivé, les
  utilisateurs n'envoient au hub que les domaines des applications : un nom du LAN sous le domaine
  parent du nœud fonctionne, un nom comme `printer.lan` non. Utilisez l'adresse IP. Avec
  `full_tunnel` activé, tous les noms que le nœud résout fonctionnent.

Un changement de la liste laisse les utilisateurs connectés. Un réseau retiré est fermé aussitôt,
connexions ouvertes comprises : le hub n'accepte une réponse que d'un réseau ouvert à cet instant,
de sorte qu'un appareil qui continue d'émettre, comme une caméra, n'atteint plus non plus les
utilisateurs. Un nouveau réseau arrive à la prochaine connexion de chaque utilisateur. Demandez aux
utilisateurs de NetworkManager de désactiver et réactiver le VPN après un changement : sinon ils
perdent leurs routes VPN à la prochaine reconnexion automatique, et leur trafic sort en dehors du
VPN. La commande `openvpn` ne demande rien.

Un enregistrement échoue quand le hub ne peut pas recharger ses règles. Les anciennes règles
peuvent alors être encore chargées. Un réseau retiré peut donc être encore ouvert. Le journal
indique ce qui est chargé quand le hub peut le lire, et `lan_state` et `exit_state` le montrent :
`open` avec l'accès désactivé ou une liste vide, ou avec `full_tunnel` désactivé, signifie que les
anciennes règles l'acceptent toujours. Lisez les journaux du module, puis enregistrez à nouveau.

Avant de remplir la liste, mettez à jour l'instance de chaque nœud de ce hub. Un nœud publie les
adresses de sa machine, pour que le hub puisse les refuser. Tant qu'un nœud ne les a pas
publiées, le LAN reste fermé pour tout le monde. La sortie Internet et les nœuds restent ouverts.

Un nœud envoie ses adresses au nœud leader. Pendant que le leader est éteint, un nœud qui reçoit
une nouvelle adresse laisse le hub avec l'ancienne, de sorte que sa nouvelle adresse répond à
travers le LAN. Après une panne du leader, si un nœud a changé d'adresse entre-temps, enregistrez
les paramètres du hub.

`get-configuration` renvoie `lan_access`, à true quand l'accès est activé et que la liste n'est
pas vide. `lan_networks` est la liste enregistrée, même quand l'accès est désactivé : à elle
seule, elle n'indique pas que le LAN est ouvert. Lisez `lan_access`, ou `lan_state` pour les
règles chargées. `node_networks` donne les réseaux des boutons.

`lan_state` est lu à partir des règles chargées :

- `off` : l'accès est désactivé ou la liste est vide, et aucune règle n'accepte un réseau, ou
  l'instance est un nœud d'un hub. Avec l'accès désactivé, les nœuds qui n'ont pas publié leurs
  adresses ne comptent pas.
- `open` : les règles acceptent les réseaux listés. Avec l'accès désactivé ou une liste vide, un
  enregistrement en échec a laissé les anciennes règles chargées : enregistrez à nouveau.
- `closed` : le hub n'a pas pu charger ses règles, ou un nœud de `lan_blocked_by` n'a pas publié
  ses adresses. Les utilisateurs atteignent les nœuds, pas le LAN. Lisez les journaux du module.
  Pour chaque nœud nommé, mettez à jour son instance, ou retirez-le du hub s'il l'a quitté.
  Enregistrez ensuite à nouveau les paramètres du hub.
- `unknown` : le serveur est arrêté, ou ses règles ne sont pas encore chargées.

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
connexion. Il renvoie aussi `expires_at`, vide sans date de fin, et `expired`, à true une fois que
le nœud hub l'a dépassée.
`allow_internet` et `allow_lan` sont les droits enregistrés du compte, voir ci-dessous.

- `remove-account` révoque le certificat et ferme la session.
- `disable-account` ferme la session et refuse toute nouvelle session, dans tous les modes de
  connexion. Le certificat reste valide. `enable-account` rend donc l'accès avec le même profil.
  Un compte désactivé ne peut pas obtenir, confirmer ou réinitialiser un authentificateur, ni
  renouveler son certificat.
- `renew-account` révoque le certificat, en émet un nouveau et ferme la session.
  L'authentificateur et l'historique des connexions sont conservés. Le profil déjà envoyé cesse de
  fonctionner. Envoyez donc le nouveau. Utilisez cette action quand un portable est perdu mais que
  le compte doit rester.
- `kill-session` ferme la session ouverte et demande au client de s'arrêter au lieu de se
  reconnecter. Le jeton de session cesse aussi de fonctionner. L'utilisateur saisit donc à nouveau
  le mot de passe et le code. Elle renvoie `no_session` si le compte n'est pas connecté.

Quand la session ouverte ne peut pas être fermée, ces quatre actions échouent, pour que vous
sachiez qu'elle est peut-être encore ouverte. `disable-account` et `renew-account` ont enregistré
leur changement : exécutez `kill-session` pour réessayer. `remove-account` a révoqué le
certificat mais conserve le compte : exécutez-la à nouveau.

Les certificats et la liste de révocation durent 10 ans, l'autorité de certification 20 ans. La
page État avertit 90 jours avant l'expiration de l'autorité de certification.

### Date de fin

Un compte peut avoir une date de fin. À partir de ce moment, le compte est refusé dans tous les
modes de connexion, comme un compte désactivé. Sans date, il n'y a pas de limite, et les comptes
plus anciens n'en ont pas.

```sh
api-cli run module/roadwarrior1/add-account --data '{"name": "john", "expires_at": "2027-01-01T00:00:00Z"}'
api-cli run module/roadwarrior1/set-account-expiry --data '{"name": "john", "expires_at": "2027-07-01T00:00:00Z"}'
api-cli run module/roadwarrior1/set-account-expiry --data '{"name": "john", "expires_at": ""}'
```

- `expires_at` est le premier instant de refus, en UTC. À cette seconde, la connexion est refusée.
  Le serveur lit l'horloge du nœud hub.
- La page Comptes demande le dernier jour d'accès, dans le fuseau horaire du navigateur. Elle
  envoie le minuit qui termine ce jour.
- `set-account-expiry` nécessite les deux champs. Un `expires_at` vide retire la date. Un
  `expires_at` absent est une erreur et ne change rien.
- Une valeur qui n'est pas une date comme celle ci-dessus est refusée avec `invalid_expires_at`.
  Une date présente ou passée est refusée avec `expires_at_past`. Envoyer la date déjà enregistrée
  ne fait rien, même si elle est passée.
- Un compte expiré garde son certificat et son profil. Une date ultérieure, ou aucune date, permet
  au même profil de se reconnecter. Vous pouvez toujours activer, renouveler, enrôler ou
  télécharger d'abord un compte expiré.
- `enable-account` ne modifie pas la date. Un compte désactivé et expiré est refusé comme
  désactivé.

Ce qui arrive à une session ouverte :

- À la date de fin, le serveur ferme la session. Le client s'en aperçoit environ une minute plus
  tard, réessaie et est refusé. Pendant cette minute, il semble connecté, mais rien ne passe.
- Une date plus proche, ou une première date, ferme aussitôt la session ouverte, comme
  `disable-account`. L'utilisateur se reconnecte à la main et reçoit la nouvelle limite. En mode
  mot de passe, l'utilisateur saisit à nouveau le mot de passe.
- Une date ultérieure, ou aucune date, conserve la session. Elle se ferme quand même à l'ancienne
  date, puis le client revient seul en environ une minute.
- Si la session ouverte ne peut pas être fermée, `set-account-expiry` échoue et son journal
  l'indique. La date est enregistrée, mais la session peut rester ouverte. Envoyez à nouveau la
  même date : elle tente une fois de plus de fermer la session. Sans un tel échec, la même date ne
  fait à nouveau rien.
- Une date de fin que le serveur ne peut pas lire refuse le compte, avec `error` dans l'historique
  des connexions. Cela arrive si `expires_at` a été modifié à la main dans `accounts.json`, et
  `list-accounts` affiche alors le compte comme expiré. Définissez une nouvelle date avec
  `set-account-expiry`.

### Internet et réseau local par compte

Chaque compte a deux droits. `allow_internet` lui permet d'accéder à Internet par le hub.
`allow_lan` lui permet d'atteindre les réseaux derrière le hub. Les deux sont activés pour un
nouveau compte, et pour tout compte créé avant ces droits.

```sh
api-cli run module/roadwarrior1/add-account --data '{"name": "john", "allow_internet": false}'
api-cli run module/roadwarrior1/set-account-rights --data '{"name": "john", "allow_internet": true, "allow_lan": false}'
```

- `add-account` accepte les deux champs en option. Un champ absent donne le droit.
- `set-account-rights` nécessite les trois champs. Un champ absent est une erreur et ne change
  rien. Un compte inconnu échoue avec `account_not_found`.
- Les paramètres du hub restent les interrupteurs principaux. Un droit ne donne rien tant que
  `full_tunnel` ou `lan_access` est désactivé. Le droit est conservé, et fonctionne quand le
  paramètre est réactivé.
- `list-accounts` renvoie les droits enregistrés, quels que soient les paramètres du hub.
- Une valeur autre que `true` ou `false`, écrite à la main dans `accounts.json`, ne donne aucun
  droit. Le module la journalise. `set-account-rights` écrit à nouveau une valeur propre.

Ce qu'un changement fait à une session ouverte :

- Un droit retiré ferme l'accès aussitôt, et ferme la session de ce compte. Les autres
  utilisateurs restent connectés. L'utilisateur se reconnecte à la main. En mode mot de passe,
  l'utilisateur saisit à nouveau le mot de passe. Cela se produit aussi quand le paramètre du hub
  est désactivé.
- Un droit accordé conserve la session. Il prend effet à la prochaine connexion : l'utilisateur
  désactive puis réactive le VPN.
- Si la session ne peut pas être fermée, `set-account-rights` échoue et son journal l'indique. Les
  droits sont enregistrés. Envoyez à nouveau les mêmes valeurs : la commande ferme la session cette
  fois-ci, si le compte n'a toujours pas le droit. Sans un tel échec, les mêmes valeurs ne ferment
  à nouveau personne. Elles écrivent aussi à nouveau les droits pour le serveur.
- La commande fonctionne aussi avec le serveur arrêté ou encore en démarrage : aucune session n'est
  ouverte à ce moment-là.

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

Si le hub ne peut pas lire ou appliquer les droits lors d'une connexion, le compte n'atteint que
les nœuds, et le journal du serveur en indique la raison. Si le hub ne peut pas dire si l'adresse
VPN détient encore un droit de son dernier utilisateur, il refuse la connexion avec `error` dans
l'historique des connexions.

Les droits sont dans `accounts.json`. La sauvegarde, une restauration, un clonage et un
déplacement les conservent donc. Un retour à une version qui ne les connaît pas rend les deux
droits à chaque compte.

### Profil

Dans la page Comptes, **Télécharger le profil** donne `NAME@HOST.ovpn`.
**Télécharger l'archive ZIP** donne un zip avec le même profil, les clés en fichiers séparés
(`ca.crt`, `NAME.crt`, `NAME.key`, `tls-crypt.key`) et un second profil,
`NAME@HOST-separate-files.ovpn`, qui pointe vers eux. Utilisez l'archive pour un client qui
demande chaque fichier à part, comme les paramètres réseau de GNOME.

Le profil contient l'autorité de certification, le certificat et la clé du client, et la clé
tls-crypt. Les routes et les paramètres DNS n'y figurent pas : le serveur les pousse à chaque
connexion. En mode mot de passe, il demande le nom d'utilisateur et le mot de passe. Le code de
l'authentificateur n'est pas dans le profil : le serveur le demande quand le compte en a un. Le
profil continue donc de fonctionner quand un authentificateur est configuré plus tard.

En mode certificat, le profil seul donne l'accès. Envoyez-le par un canal sûr. Donnez à
l'utilisateur le [guide de l'utilisateur](user-guide.md) avec lui.

En ligne de commande :

```sh
api-cli run module/roadwarrior1/download-client-config --data '{"name": "john"}'
```

`download-client-config` et `enroll-totp` chiffrent leur sortie pour le navigateur qui envoie une
`public_key`, comme le fait l'interface. Le core conserve la sortie des tâches dans Redis pendant
quelques heures, et seul du texte chiffré y arrive. Sans `public_key`, la sortie est en clair et
Redis la réplique sur chaque nœud, avec la clé du client ou le secret TOTP. N'utilisez cette forme
que pour le dépannage.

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
api-cli run module/roadwarrior1/get-login-history --data '{"name": "john"}'
api-cli run module/roadwarrior1/get-login-history --data '{}'
```

Trois champs facultatifs restreignent et protègent le résultat :

- `from` : première seconde de la période, en secondes depuis 1970. Un événement à cet instant est
  renvoyé.
- `to` : fin de la période, en secondes depuis 1970. Un événement à cet instant n'est pas renvoyé.
- `public_key` : clé SPKI RSA-OAEP en base64. La sortie contient alors uniquement `sealed`, avec
  `encoding` à `gzip` : l'historique est compressé avec gzip, puis chiffré. Aucun nom ni aucune
  adresse n'y est lisible.

```sh
api-cli run module/roadwarrior1/get-login-history --data '{"name": "john", "from": 1767225600, "to": 1769904000}'
```

La commande renvoie les connexions, les déconnexions et les tentatives refusées, les plus récentes en
premier. Une déconnexion contient la durée de la session et le trafic. Un refus contient une
raison : `wrong_password`, `wrong_code`, `challenge_expired`, `code_reused`, `account_disabled`,
`account_expired`, `totp_not_enrolled`, `certificate_mismatch` ou `error`.

Ces erreurs mettent fin à l'action : `invalid_period` quand `from` n'est pas inférieur à `to`,
`invalid_public_key` pour une clé qui n'est pas une clé RSA de 2048 bits ou plus,
`server_not_running` avec une clé quand le serveur est arrêté, et `history_too_large` quand le
résultat scellé dépasse 7.5 Mo de gzip. Rien n'est coupé en silence : choisissez une période plus
courte. Une lecture de l'historique en échec fait aussi échouer l'action. Sans clé, un serveur
arrêté donne une liste vide.

Sans `public_key`, l'historique en clair reste dans Redis pendant des heures. N'utilisez donc cette
forme que pour le dépannage en tant que root.

L'historique conserve un an d'événements. Une instance chargée en conserve moins : quand le fichier
dépasse 32 Mo, seuls les 100000 derniers événements restent.

Le bouton **Télécharger l'historique des connexions** de la page Comptes ouvre une fenêtre pour
choisir la période. Elle commence avec les 30 derniers jours, aujourd'hui compris, et rien n'est
téléchargé tant que vous n'avez pas cliqué sur **Télécharger le JSON**. Les deux jours sont inclus
en entier, dans le fuseau horaire du navigateur. Effacez une date pour laisser ce côté ouvert. Avec
les deux dates vides, vous obtenez tout ce que le serveur conserve : un an au plus, et moins sur un
serveur chargé. Si le résultat est trop volumineux, la fenêtre affiche un message à côté des
dates : choisissez une période plus courte et réessayez. Le téléchargement est chiffré de la même
façon, et le fichier JSON ne change pas. La fenêtre d'un compte a son propre filtre par date et ne
change pas.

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

La page **Sessions** liste les sessions ouvertes, s'actualise toutes les 30 secondes et permet
d'en déconnecter une.
`get-vpn-status` renvoie si le serveur fonctionne, les sessions ouvertes et la date d'expiration de
l'autorité de certification.

## DNS

Le hub exécute un résolveur sur la première adresse du réseau VPN, par exemple `10.8.0.1`. Il
répond aux noms d'hôte des routes HTTP de chaque nœud du hub avec l'adresse de ce nœud dans le
VPN. Il transmet le realm Samba de chaque contrôleur de domaine partagé à ce contrôleur. Les
autres noms vont au résolveur du nœud hub.

L'hôte du serveur VPN n'est jamais résolu à travers le VPN. Un client peut donc toujours se
reconnecter, sauf si `full_tunnel` est activé : le client demande alors tous les noms à travers le
VPN. Un profil créé avec `full_tunnel` activé résout l'hôte avant de se connecter. Il n'a donc pas
besoin du résolveur VPN pour revenir.
Utilisez un nom dédié, comme `vpn.example.org`. S'il s'agit du FQDN du nœud, cluster-admin sur ce
nom reste en dehors du tunnel.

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
leader. Pour le rouvrir, lisez la route, videz sa liste d'adresses autorisées, et réécrivez-la :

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
partir de là.

Une ouverture de session par le réseau avant l'ouverture de la session Windows, pour un nouvel utilisateur ou un mot de passe
expiré, nécessite que le VPN soit actif avant que Windows demande le mot de passe. Seul le mode
`certificate` le permet, avec le profil lancé par le service OpenVPN. La jonction d'un ordinateur
au domaine à travers le VPN n'est pas testée.

## Sauvegarde, restauration, clonage et déplacement

La sauvegarde contient les paramètres, la PKI avec la liste de révocation, les comptes avec leur
date de fin et leurs droits, les secrets des authentificateurs, les codes utilisés, l'historique
des connexions et l'adresse VPN de chaque compte. Un nœud d'un hub conserve aussi sa clé de lien
et son certificat. L'accès aux réseaux derrière le hub et sa liste sont conservés, activé ou non.

Une restauration, un clonage ou un déplacement exécute à nouveau `configure-module` avec les
paramètres enregistrés. Il crée le tun, la zone du pare-feu et, pour un hub, le port public sur le
nœud cible. L'autorité de certification est la même. Les profils déjà envoyés restent donc
valides. Ils pointent vers l'ancien hôte jusqu'à ce que le nom d'hôte pointe vers le nouveau nœud.

Sur le même nœud que l'instance d'origine, la copie ne peut pas prendre le même port et le même
réseau. Elle reste arrêtée et journalise le conflit. Quand l'originale est supprimée, la copie
démarre toute seule : une restauration ou un déplacement avec « remplacer » se termine ainsi. Après
un simple clonage, supprimez l'originale ou modifiez les paramètres de la copie.

Le clone d'un nœud d'un hub ne réutilise pas la jonction de son original : faites-le rejoindre à
nouveau. Un nœud restauré avant son hub reste arrêté et démarre quand le hub est configuré.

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

Un utilisateur se connecte mais ne peut pas ouvrir une application :

- Suivez les vérifications du [guide de l'utilisateur](user-guide.md#vérifier-la-connexion).
- Sous Linux avec NetworkManager, vérifiez que la connexion n'utilise le VPN que pour ses propres
  réseaux quand `full_tunnel` est désactivé, et pour tout le trafic quand il est activé.
- Vérifiez que la route de l'application autorise le réseau VPN, ou autorise tout le monde.

Un utilisateur reste connecté après un changement de `full_tunnel`, le web fonctionne mais pas les
applications de l'entreprise : sous Linux avec NetworkManager, le VPN a perdu ses routes, et le
trafic sort en dehors du VPN. Désactivez-le et réactivez-le. Un redémarrage du hub n'a le même
effet que si le compte reçoit une autre adresse VPN, ce qui est rare : voir
[Adresses VPN stables](network.md#adresses-vpn-stables).

Un utilisateur reste connecté après une longue coupure du hub, et rien ne fonctionne, pas même le
web : sous Linux avec NetworkManager et un nom d'hôte dans le profil, le VPN est bloqué.
Désactivez-le et réactivez-le.

Un utilisateur Linux de la commande `openvpn` ne peut pas se connecter après l'activation de
`full_tunnel`, avec `Linux can't add IPv6 to interface tun0` : IPv6 est désactivé sur ce système.
L'utilisateur ajoute l'option du
[guide de l'utilisateur](user-guide.md#linux-avec-la-commande-openvpn).

Un utilisateur ne peut pas se connecter après l'activation de **Exiger l'échange de clés
post-quantique**, avec `TLS handshake failed` dans l'application : l'application est peut-être trop
ancienne, ou le réseau bloque peut-être le VPN. Le journal du hub contient `no suitable key share`
ou `no shared cipher` pour une application trop ancienne. L'utilisateur met alors l'application à
jour, ou vous désactivez l'interrupteur. Sans ces lignes, examinez d'abord le réseau et le serveur.
Voir [Exiger l'échange de clés post-quantique](#exiger-léchange-de-clés-post-quantique).

Un nœud affiche son lien coupé dans la page Nœuds : vérifiez que le hub fonctionne et que le VPN
du cluster fonctionne entre les deux nœuds.

cluster-admin répond 403 : sa route n'autorise que le réseau VPN, et vous êtes en dehors du VPN ou
le VPN est arrêté. Connectez le VPN, ou rouvrez la route par SSH sur le leader avec la commande de
[Réserver cluster-admin au VPN](#réserver-cluster-admin-au-vpn).
