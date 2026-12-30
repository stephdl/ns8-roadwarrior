# Fonctionnement du réseau

[English](../network.md) · **Français** · [Español](../es/network.md) · [Italiano](../it/network.md) · [Deutsch](../de/network.md)

Cette page explique le trajet d'un client VPN, depuis Internet jusqu'aux applications web du nœud, et jusqu'aux autres nœuds du cluster.

Une instance est soit un hub, par défaut, soit un nœud d'un hub, un spoke. Un hub sans nœud sert les applications de son propre nœud. Voir [Un hub et ses nœuds](#un-hub-et-ses-nœuds) pour les autres nœuds.

## Les éléments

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

Le module fonctionne en rootless. Il ne peut donc pas créer de périphériques réseau ni de règles de pare-feu sur le nœud. Il les demande au core :

- `add_tun` crée le périphérique tun du spoke avec son adresse sur le lien, par exemple `10.8.1.2/23`.
- `add_custom_zone` place le tun dans sa propre zone firewalld. Cette zone n'ouvre que les ports dont les clients ont besoin.
- `add_public_service` ouvre le port UDP de l'instance du côté public.

Le serveur des utilisateurs, le serveur de lien et le résolveur fonctionnent dans un espace de noms réseau privé, qui appartient au module. Ils y créent leurs propres périphériques tun et routent entre eux. Le spoke fonctionne avec le réseau de l'hôte et reçoit son tun du core. Il ne configure lui-même ni adresses ni routes (`ifconfig-noexec`, `route-noexec`).

## Une connexion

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

En mode certificat, les étapes du mot de passe et du code sont omises : le certificat seul donne l'accès.

L'état du défi dure 3 minutes et ne fonctionne qu'une fois.

`ovpn-connect` s'exécute à chaque nouvelle session, dans les deux modes. Pour un compte avec une date de fin, il écrit
`session-timeout` dans les options de la session sur le serveur : les secondes restantes, au plus
2147483647. Le serveur ferme la session à la fin. Une valeur de 0 ou moins, ou au-dessus de ce plafond,
ouvrirait la session sans limite. Un compte sans temps restant est donc refusé à la place.

`session-timeout` n'est pas poussé au client. Le nombre change à chaque connexion, et un client qui
reçoit des options modifiées ferme et rouvre son tun quand il se reconnecte : NetworkManager perd alors ses
routes. Le client n'apprend donc la fin que lorsque son ping expire, environ une minute plus tard. Il
réessaie et est refusé.

Le jeton de session est aussi vérifié par rapport à la date de fin : une reconnexion ou une renégociation après la
fin est refusée, avec `account_expired` dans l'historique des connexions.

Les dates de fin sont dans `/run/ovpn/expiry.json`. Un fichier absent signifie aucune date. Un fichier que le serveur
ne peut pas lire, ou une valeur qui n'est pas un nombre entier pour ce compte, refuse la connexion avec
`error` : une défaillance ne doit pas laisser entrer un compte expiré sans limite. Les autres comptes ne sont pas
affectés par une mauvaise valeur.

### L'échange de clés

Le tunnel des utilisateurs prend le meilleur échange de clés que les deux côtés connaissent. Avec un client récent, c'est `X25519MLKEM768`. Un client plus ancien utilise `X25519`, ou TLS 1.2. Avec **Exiger l'échange de clés post-quantique** activé, le serveur des utilisateurs reçoit `tls-groups X25519MLKEM768`. Un client qui ne le propose pas échoue à la négociation : `no suitable key share` pour X25519, `no shared cipher` pour TLS 1.2. Avec l'interrupteur désactivé, la ligne n'y est pas et le fichier est le même qu'avant l'existence de l'option. Le lien entre les nœuds a toujours cette ligne. Il ne dépend donc pas de l'interrupteur.

## Où les paquets peuvent aller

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

Le nœud ne route pas les paquets venant de la zone du tun. Un client atteint donc les services des nœuds qui ont rejoint le hub, et rien d'autre, sauf si `full_tunnel` est activé ou si `lan_access` est activé avec un réseau dans `lan_networks`. La route par défaut du client reste sur son propre réseau : son trafic Internet n'entre pas dans le VPN, sauf si `full_tunnel` est activé.

La zone du nœud ne route jamais, et un module rootless ne peut pas ajouter de politique firewalld. Internet et le LAN sont donc atteints depuis le pod du hub : il masque (masquerade) les utilisateurs derrière l'adresse du nœud hub, sans firewalld. Internet nécessite `full_tunnel` activé, le LAN `lan_access` activé avec un réseau dans `lan_networks`.

La sortie refuse les adresses du nœud hub, lues à chaque démarrage, chaque enregistrement et chaque événement : une adresse ajoutée plus tard n'est refusée qu'à partir de ce moment, et un enregistrement des paramètres l'applique aussitôt. La passerelle et les voisins du nœud ne sont refusés que lorsqu'ils sont sur un réseau privé.

Le SSH d'un nœud est rejeté depuis le VPN par défaut. Un DC Samba partagé obtient une route vers son adresse, qui est souvent l'adresse LAN du nœud. Le SSH vers cette adresse entre alors dans le VPN et échoue, tandis que le SSH vers l'adresse publique continue de fonctionner. « Ouvrir SSH au VPN », défini sur chaque nœud, accepte le SSH des utilisateurs du VPN. Il n'ouvre pas le SSH sur l'adresse d'un DC que détient le pod du hub, voir [Un DC Samba sur une adresse du nœud hub](#un-dc-samba-sur-une-adresse-du-nœud-hub). Le module trouve le port de sshd parmi les ports que le pare-feu du nœud ouvre : il garde ceux qui répondent avec une bannière SSH, 22/tcp si aucun ne le fait. Un port déplacé plus tard est appliqué au prochain enregistrement des paramètres.

### Un DC Samba sur une adresse du nœud hub

Le pod du hub fonctionne avec pasta. pasta copie dans le pod chaque adresse de la carte principale du nœud. Un DC sur l'une de ces adresses, l'adresse principale ou une seconde, est alors local au pod : le pod prend son trafic pour le sien et ne le transmet jamais au nœud. Un DC sur une autre carte, ou sur un autre nœud, n'est pas dans le pod et emprunte sa route de lien comme avant. Son adresse ouvre alors ce que la zone du nœud ouvre : les ports Samba, 80 et 443 avec cluster-admin, 53, et SSH avec « Ouvrir SSH au VPN ». 9090 et 9100 restent fermés.

`ovpn-firewall` trouve ces DC : les adresses de `S2S_ROUTES` que `ip -4 addr` montre dans le pod. Pour chacune, il ajoute des règles ip, pour que l'utilisateur aille au DC par le lien :

| Pref | Règle | Rôle |
| --- | --- | --- |
| 50 | vers le DC, depuis `tunrw` : table `main`, une route /32 uniquement | l'utilisateur va sur le lien |
| 51 | la même depuis `lo` | le résolveur du pod, et la vérification de source des réponses |
| 52 | vers le DC, depuis `tunrw` : unreachable | pas de route de lien, pas de sortie |
| 100 | table `local`, déplacée depuis la pref 0 | les règles ci-dessus doivent passer en premier |

Sans un tel DC, le pod conserve les règles par défaut 0, 32766 et 32767.

La chaîne forward filtre ce DC avant la règle qui accepte le lien. Vers le lien, elle accepte les ports Samba et le ping. Elle rejette le reste : SSH, cluster-admin sur 80 et 443, 9090, 9100. La liste vient de `FW_DC_TCP_PORTS` et `FW_DC_UDP_PORTS` dans `firewall.env`, les ports Samba du module. Le DC voit l'adresse VPN de l'utilisateur. Les règles du DC viennent avant la chaîne `exit`. `node_addrs` n'attrape donc jamais le DC, et le masquerade ignore le lien.

Chaque étape laisse le DC fermé, jamais ouvert. Les règles s'ouvrent dans l'ordre : filtre, 52, 100, retrait de 0, 51, 50. Elles se ferment dans l'ordre 50, 51, 52, puis la pref 0 revient avant que 100 disparaisse. Une règle déjà correcte n'est jamais retirée : les connexions ouvertes restent. Si les règles de base échouent, aucune règle ip ne change. Si une commande `ip` échoue, le script journalise une ligne et se termine avec 0 : le VPN démarre sans ce DC. Le serveur des utilisateurs et le serveur de lien exécutent le script en même temps au démarrage du pod : un verrou dans `/etc/openvpn/run` les fait s'attendre l'un l'autre.

Les règles suivent le DC à chaque démarrage, enregistrement et événement. Un nouveau `tunrw` les reprend. Tant que le serveur de lien est arrêté, le DC est injoignable.

### Tout le trafic par le hub

Avec `full_tunnel` activé, le hook `client-connect` pousse ces lignes à chaque session d'un compte avec le droit Internet :

```
redirect-gateway def1 ipv6
ifconfig-ipv6 fdc8:5e1b:7d30::2/64 fdc8:5e1b:7d30::1
block-ipv6
```

Le hub ne route que l'IPv4. Ces lignes envoient aussi le trafic IPv6 du client dans le tunnel, où le client le jette. Sans elles, l'IPv6 sortirait en dehors du VPN. L'adresse IPv6 est la même adresse privée pour tous les clients : rien n'est jamais routé vers elle, elle ne sert qu'à porter les routes. Le serveur n'a pas de plage IPv6. Un nom qui a à la fois une adresse IPv4 et une adresse IPv6 s'ouvre en IPv4 : la route IPv6 passe par le tunnel. La source serait donc l'adresse privée du tunnel, et le résolveur du système place l'IPv4 en premier.

Ce qui arrive à un paquet IPv6 :

- OpenVPN 2.5 à 2.7 : il entre dans le tunnel et le client le jette aussitôt.
- OpenVPN 2.4 ne connaît pas `block-ipv6` : le paquet atteint le hub, qui le jette. Le client attend, rien ne fuit.
- Un client Linux où IPv6 est désactivé refuse la session : `Linux can't add IPv6 to interface tun0`. Le hub ne peut pas le détecter. L'utilisateur ajoute `--pull-filter ignore ifconfig-ipv6`, et la retire si IPv6 est réactivé : sans l'adresse du tunnel, le client ne pose aucune route IPv6 et l'IPv6 sort en dehors du tunnel.
- NetworkManager : jeté aussi, et il se connecte avec IPv6 désactivé. Testé dans un conteneur, pas sur un vrai poste de bureau.

Un client Windows reçoit aussi `block-outside-dns`, pour que Windows ne puisse pas interroger ses autres résolveurs. Le hook lit la plateforme que le client envoie, `IV_PLAT`. Seul `win` reçoit l'option : les autres systèmes journalisent une erreur d'option. Un client qui n'envoie aucune plateforme ne la reçoit pas, et le hook journalise une ligne avec le nom du compte. Ce client peut avoir des fuites DNS.

Avec `full_tunnel` désactivé, les lignes poussées sont les mêmes qu'avant l'existence de cette option.

`get-configuration` renvoie `exit_state` :

- `off` : `full_tunnel` est désactivé, ou l'instance est un nœud d'un hub.
- `open` : les règles de sortie sont chargées.
- `closed` : le hub n'a pas pu charger les règles de sortie. Les utilisateurs atteignent les nœuds, pas Internet.
- `unknown` : le serveur est arrêté, ou ses règles ne sont pas encore chargées.

Il lit `ovpn-firewall status` dans le serveur des utilisateurs, ce qui ne change aucune règle. La commande affiche une ligne JSON, comme `{"exit": "open", "lan": "closed"}`. `exit` vaut `open` quand la règle avec le compteur `exit_accepted` est chargée, `lan` quand celle avec `lan_accepted` l'est. Les deux valent `unknown` quand les règles ne peuvent pas être lues.

### Réseaux derrière le hub

La chaîne forward du pod du hub accepte d'abord le trafic du lien, comme avant. Un DC sur une adresse du nœud hub est filtré juste avant, voir [Un DC Samba sur une adresse du nœud hub](#un-dc-samba-sur-une-adresse-du-nœud-hub). Puis elle saute à la chaîne `exit`, dans cet ordre :

1. réponses vers les utilisateurs : rejet depuis `node_addrs` et depuis le VPN du cluster, acceptation depuis un réseau listé vers une adresse de `lan_users`, et avec `full_tunnel` activé depuis toute adresse hors des plages privées et spéciales vers une adresse de `internet_users`. Un appareil d'un réseau retiré qui continue d'émettre est jeté au rechargement, son entrée conntrack ne le garde pas ouvert
2. adresses de `node_addrs` : rejet
3. le VPN du cluster : rejet
4. depuis une adresse de `lan_users` du réseau VPN vers un réseau de `lan_networks`, pas vers les tunnels : acceptation, compteur `lan_accepted`. Seulement avec une liste et l'accès activé
5. plages privées et spéciales : rejet
6. le reste, Internet, depuis une adresse de `internet_users` du réseau VPN : acceptation, compteur `exit_accepted`. Seulement avec `full_tunnel` activé

La politique jette ce qui reste. Avec le LAN seul, Internet est donc jeté. Les chaînes `exit` et `exit_nat` se chargent quand `full_tunnel` est activé ou que la liste n'est pas vide, en une seule transaction. Si elle échoue, `exit` est vidée : le LAN et Internet se ferment, les nœuds restent ouverts par le lien. Si les règles de base échouent, `exit` est vidée aussi. Les nœuds gardent alors les règles forward chargées auparavant, et `configure-module` échoue avec une erreur dans le journal. Les événements et `add-spoke` ne font que la journaliser. Un rechargement peut aussi échouer avant tout changement de règle : `podman exec` échoue, `s2s.env` est absent, ou le vidage échoue. Les anciennes règles peuvent alors être encore chargées. Un réseau retiré peut donc être encore ouvert. L'erreur le dit, avec l'état chargé quand le hub peut le lire. `lan_state` et `exit_state` lisent les règles chargées : avec l'accès désactivé ou une liste vide, ou avec `full_tunnel` désactivé, ils valent `open` tant que les anciennes règles acceptent encore le LAN ou Internet. Enregistrez à nouveau.

`node_addrs` contient les adresses du nœud hub, plus les adresses de chaque nœud du hub et de chaque DC Samba partagé qui sont dans un réseau listé. Une adresse publique d'un nœud reste joignable par la sortie Internet, comme avant.

Les chemins dans le pod :

| Cible | Route dans le pod | Résultat |
| --- | --- | --- |
| Un appareil du LAN principal | route connectée sur l'interface du pod | accepté, masqué, pasta ouvre la connexion depuis le nœud |
| Un appareil derrière une seconde carte | route par défaut du pod | accepté, le nœud choisit la carte, l'appareil voit l'adresse du nœud sur cette carte |
| Un DC d'un nœud, dans un LAN listé | son /32 sur le lien l'emporte sur la route LAN | accepté par la règle du lien, le DC voit l'adresse VPN |
| Le même DC, lien coupé | la route LAN | rejeté, il est dans `node_addrs` |
| Un DC du nœud hub, lien coupé | pref 52 | unreachable |
| SSH ou 9100 d'un nœud, par son adresse LAN | la route LAN | rejeté, il est dans `node_addrs` |

Le hook `client-connect` pousse une route par réseau listé à un compte avec le droit LAN, avec `full_tunnel` activé ou non. Il ignore un réseau qui contient `trusted_ip`, l'adresse depuis laquelle l'utilisateur se connecte. Quand `trusted_ip` est privée et que la session n'a pas de tunnel complet, il ignore aussi un réseau qui contient une adresse de `hub_addresses` dans `push.json` : l'adresse principale du nœud, et l'hôte s'il s'agit d'une adresse. Sinon la route vers le serveur entrerait dans le tunnel et le VPN s'arrêterait. Avec `full_tunnel` activé, le client garde une route d'hôte vers son serveur. Le hook journalise chaque route ignorée avec le nom du compte.

Avec `lan_access` désactivé, la liste reste enregistrée, mais `push.json` et `firewall.env` sont ceux d'une liste vide, octet pour octet : aucune route, aucune règle, et aucun nœud ne peut garder le LAN fermé. Le module lit la liste par une seule fonction, qui donne une liste vide quand l'accès est désactivé. Les conteneurs et leurs scripts ne connaissent pas le paramètre.

Le hook ignore aussi le /32 d'un DC quand cette adresse est dans `hub_addresses` et que `trusted_ip` est privée : l'utilisateur est au bureau, et le DC est aussi le serveur. Il le fait aussi avec `full_tunnel` activé : le /32 poussé est identique à la route d'hôte du client vers son serveur, et l'emporte. L'utilisateur atteint alors le DC par le LAN. Samba n'accepte qu'une adresse privée. Un utilisateur sur Internet ne l'utilise donc jamais comme adresse du serveur.

La liste n'est pas dans `server.env` : un changement réécrit `push.json` et `firewall.env`, puis recharge les règles, sans redémarrage. Un réseau retiré est fermé avant la fin de l'action. Une nouvelle route arrive à la prochaine connexion. Les routes sont poussées même quand le LAN est fermé : un changement des options poussées fait que NetworkManager abandonne ses routes à la reconnexion suivante.

`get-configuration` renvoie `lan_state`, `off`, `open`, `closed` ou `unknown`, et `lan_blocked_by`. Avec l'accès désactivé, `lan_state` vaut `off`, ou `open` tant que les anciennes règles sont encore chargées après un enregistrement en échec, et `lan_blocked_by` est vide. `exit_state` reste réservé à Internet : il vaut `off` quand seul le LAN est activé.

#### Adresses des nœuds

Chaque instance publie `OVPN_NODE_ADDRS` dans son environnement : toutes les adresses IPv4 de sa machine. Un hub le fait aussi : il a pu être un nœud d'un autre hub, qui le garde dans sa liste jusqu'à `remove-spoke`. Si elles ne peuvent pas être lues, la dernière valeur reste. Le core ne copie l'environnement dans Redis qu'à la fin d'une action. L'instance écrit donc aussi la clé dans le Redis du leader aussitôt, puis publie `spoke-changed`. Elle ne fait rien quand la valeur n'a pas changé et que le dernier essai est bien parti. La connexion au leader abandonne après 2 secondes, sans nouvel essai : une unité démarre même quand le leader est éteint. Un essai en échec laisse `node-addrs-pending` dans le répertoire d'état, et le prochain démarrage, enregistrement ou événement envoie à nouveau la valeur. Une instance publie au démarrage de ses unités, à chaque enregistrement, à `request-spoke-certificate`, après une restauration, un clonage ou un déplacement, à la mise à jour, et quand un hub publie `hub-changed`. Un enregistrement du hub actualise donc tous ses nœuds.

Tant qu'un nœud du hub n'a rien publié, le hub garde tout le LAN fermé et le nomme dans `lan_blocked_by`. La sortie Internet et les nœuds restent ouverts. Un nœud dont l'instance a quitté le cluster ne compte pas. Pendant un déplacement, l'originale et la copie partagent l'uuid : le hub refuse les adresses des deux. Une adresse ajoutée plus tard à un nœud est ouverte jusqu'à son prochain rafraîchissement.

### Droits de chaque compte

Chaque compte a un droit Internet et un droit LAN. Le module les écrit dans `/run/ovpn/rights.json`, à chaque démarrage et à chaque changement d'un compte : `{"alice": {"allow_internet": true, "allow_lan": false}}`. Tous les comptes sont listés, avec les deux clés. `accounts.json` ne conserve que `false` : un droit accordé n'a pas de clé. Un compte créé avant les droits a donc les deux.

La table `inet roadwarrior` contient deux ensembles d'adresses VPN, `internet_users` et `lan_users`. Les règles de sortie ci-dessus n'acceptent une adresse que si elle est dans l'ensemble du droit, et les règles de réponse n'acceptent un paquet que vers une adresse de l'ensemble. Les options poussées sont du confort, les ensembles sont la protection : un compte sans le droit Internet ne fait rien sortir avec `redirect-gateway` dans son profil, et un compte sans le droit LAN ne reçoit aucune réponse du LAN avec la route ajoutée à la main. Les ensembles ne suivent que les droits, pas les paramètres du hub : un LAN ouvert plus tard fonctionne pour les sessions ouvertes. Les règles du lien et les règles du DC viennent avant la sortie et ne lisent pas les ensembles.

Les hooks :

- `client-connect`, `ovpn-connect`, s'exécute avant les options poussées. En une seule transaction nft, il retire l'adresse VPN des deux ensembles, puis l'ajoute aux ensembles des droits. Une adresse ne garde donc jamais un droit de son dernier utilisateur. Seul un `true` clair dans `rights.json` donne un droit : un fichier absent ou endommagé, un compte qui n'y figure pas ou une autre valeur n'en donne aucun, et journalise une ligne. Si nft échoue, la session ne reçoit pas non plus le droit dans les options poussées. Le hook lit alors les ensembles : si l'adresse est encore dans l'un d'eux, ou si les ensembles ne peuvent pas être lus, il refuse la connexion avec `error`. Sinon la session n'atteint que les nœuds.
- `client-disconnect`, `ovpn-disconnect`, retire l'adresse des deux ensembles, puis enregistre la déconnexion. Il l'enregistre même quand nft échoue, et journalise l'échec. Il s'exécute aussi après une connexion refusée.
- OpenVPN exécute les hooks sans `PATH` : ils appellent `/usr/sbin/nft`.

La vérification « bureau » des routes LAN lit le tunnel complet de la session, pas celui du hub : un compte sans le droit Internet n'a pas de route d'hôte vers son serveur.

`ovpn-firewall start` vide les ensembles, dans la transaction des règles de base. Seul le serveur des utilisateurs l'exécute, à son démarrage, avant que son tunnel existe : aucune session n'est ouverte, et un plantage du serveur laisse des adresses qu'aucun hook de déconnexion n'a retirées. Un simple `ovpn-firewall`, exécuté par le serveur de lien, un enregistrement ou un événement, conserve les ensembles. Un redémarrage du serveur de lien, un enregistrement et un changement de la liste LAN conservent donc les droits des sessions ouvertes.

Lors d'une seconde connexion du même compte, ou d'un redémarrage logiciel (soft restart) du client, OpenVPN exécute d'abord le hook de déconnexion de l'ancienne session, puis le hook de connexion de la nouvelle, qui ne démarre qu'après la fin du premier. L'ancienne session ne retire donc jamais l'adresse de la nouvelle.

`set-account-rights` écrit les fichiers, puis exécute `ovpn-mgmt enforce NAME` dans le serveur des utilisateurs. Pour chaque session ouverte du compte, il compare les ensembles avec `rights.json`. Une adresse présente dans l'ensemble d'un droit que le compte a perdu quitte d'abord cet ensemble, puis toutes les sessions du compte sont fermées, comme avec `disable-account`. L'accès se ferme donc aussitôt, même si le client ignore la coupure. `enforce` ne fait que retirer une adresse d'un ensemble, il n'en ajoute jamais : l'adresse peut déjà appartenir à un autre compte. Si les ensembles ne peuvent pas être lus, les sessions sont fermées quand il manque un droit au compte. Un droit accordé ne fait rien avant la connexion suivante. Un retrait ou une coupure en échec fait échouer l'action. L'absence de session ouverte n'est pas une erreur, et un serveur qui ne répond pas encore sur sa socket de gestion non plus : aucune session n'est ouverte à ce moment-là.

Après une coupure en échec, l'adresse est déjà hors des ensembles. Un simple `enforce` ne trouverait donc rien à faire. `set-account-rights` garde le compte dans `rights-kill-pending.json` dans le répertoire d'état, et l'appel suivant exécute `ovpn-mgmt enforce NAME --retry` : il ferme les sessions s'il manque toujours un droit au compte. Un appel qui réussit, ou qui trouve le serveur arrêté, retire le compte de la liste. Un appel sans coupure en attente ne ferme personne quand aucun ensemble ne contient quelque chose en trop.

### Reconnexion après une coupure

Un client garde son tun pendant une reconnexion (`persist-tun`). Avec tout le trafic dans le tunnel, une nouvelle requête DNS pour l'hôte du serveur partirait dans le tunnel mort, et le client ne reviendrait jamais. Avec `full_tunnel` activé, le profil contient donc aussi `preresolve` : le client résout l'hôte avant de se connecter, et garde cette adresse. La ligne est dans le profil unique et dans les deux profils du zip.

`preresolve` est omis avec `full_tunnel` désactivé. Un client en tunnel fractionné suit alors un hub qui reçoit une nouvelle adresse. Avec `preresolve`, un client doit être redémarré à la main après le déplacement du hub vers une autre adresse.

Un profil créé quand `full_tunnel` était désactivé n'a pas de `preresolve` : il faut le télécharger à nouveau. NetworkManager ignore `preresolve`. Avec un nom d'hôte dans le profil, il peut rester bloqué après une longue coupure : désactivez et réactivez le VPN.

### Adresses VPN stables

Le serveur des utilisateurs enregistre l'adresse VPN de chaque compte dans `/etc/openvpn/ipp.txt`, toutes les 30 secondes et quand il s'arrête. Un compte reçoit la même adresse après un redémarrage du hub. NetworkManager perd ses routes du tunnel quand une reconnexion apporte une autre adresse, et envoie alors le trafic en dehors du tunnel. Cela vaut aussi avec `full_tunnel` désactivé. Le fichier ne peut pas aider une session NetworkManager ouverte pendant que `full_tunnel` change : les options poussées changent, et elle perd ses routes de la même façon jusqu'à ce que l'utilisateur la désactive puis la réactive.

OpenVPN traite ce fichier comme une suggestion :

- Une adresse attribuée pour la première fois dans les 30 dernières secondes avant un plantage peut être perdue.
- Un autre compte qui se connecte en premier prend une adresse libre, pas une adresse connue.
- Quand toutes les adresses sont connues, celle libérée en premier est réattribuée. Utilisez un réseau plus grand que le nombre de comptes.
- Un compte supprimé garde sa ligne jusqu'à ce que l'adresse soit nécessaire.
- Les lignes hors d'un nouveau réseau sont ignorées.

Le fichier se trouve dans le volume du serveur. Il suit donc un redémarrage, une mise à jour, une sauvegarde, un clonage et un déplacement. Aucun droit ni filtre ne peut s'y fier : les hooks reçoivent la vraie adresse de la session.

## Réserver une application aux clients VPN

Le hub ne fait pas de NAT vers les nœuds et Traefik fonctionne sur le réseau de l'hôte. Il voit donc la vraie adresse VPN du client, par exemple `10.8.0.2`. Une route HTTP avec « Restrict access from » (Restreindre l'accès depuis) défini sur le réseau VPN n'accepte alors que les clients du VPN.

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

Pour que cela fonctionne, le client doit joindre l'application à travers le VPN. C'est le rôle du DNS ci-dessous.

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

Les noms des routes HTTP et le FQDN du nœud hub se résolvent en l'adresse du spoke du nœud qui les sert. Leur trafic entre dans le VPN et Traefik voit `10.8.0.x`. Sans le résolveur du VPN, le même nom donne l'adresse publique : le trafic contourne le tunnel et une application réservée au VPN répond 403.

Le serveur pousse le résolveur de plusieurs façons, pour que chaque client en trouve une qu'il connaît :

- `dhcp-option DNS 10.8.0.1`, pour tous les clients ;
- `dhcp-option DOMAIN <domain>`, pour que NetworkManager et Windows envoient ces domaines au résolveur du VPN ;
- `dns server 0 address` et `resolve-domains`, le DNS fractionné des clients OpenVPN 2.6. `resolve-domains` est omis quand `full_tunnel` est activé. Ces clients envoient donc tous les noms au résolveur du VPN ;
- `dns search-domains` : un client OpenVPN 2.7 abandonne les lignes `dhcp-option DOMAIN` quand il reçoit des options `dns`, et les reconstruit à partir de cette liste pour NetworkManager.

OpenVPN ignore une ligne d'option de plus de 256 caractères. `resolve-domains` et `search-domains` sont donc répartis sur plusieurs lignes, et le client les réunit.

Les domaines sont les domaines parents des noms de routes et du FQDN du nœud, plus le realm Samba quand le serveur de fichiers est ouvert. Quand l'hôte VPN partage l'un de ces domaines, les noms d'hôte complets sont poussés à la place du domaine.

L'hôte du serveur VPN est volontairement laissé de côté. Sinon, un client qui conserve le résolveur du VPN pendant une reconnexion chercherait le serveur à l'intérieur du tunnel. Ce n'est plus le cas quand `full_tunnel` est activé : le client demande alors tous les noms à travers le VPN, serveur compris.

Quand une route HTTP est ajoutée ou retirée, l'événement `hosts-changed` réécrit la liste de dnsmasq. Le hook `client-connect` du serveur pousse les routes et les domaines, relus à chaque session : un nouveau domaine parvient à un client à sa prochaine connexion, sans redémarrage du serveur.

## Clients Windows du domaine

Avec `expose_samba` activé, le VPN ouvre les ports du contrôleur de domaine, NTP compris, et le realm est résolu à travers le tunnel.

- Un ordinateur déjà joint au domaine ouvre la session avec ses identifiants en cache, puis l'utilisateur connecte le VPN. Kerberos, les partages et les stratégies de groupe fonctionnent à partir de là, les stratégies à leur prochaine actualisation.
- Une ouverture de session par le réseau avant l'ouverture de la session Windows, pour un nouvel utilisateur ou un mot de passe expiré, nécessite que le VPN soit actif avant que Windows demande le mot de passe. Seul le mode `certificate` le permet, avec le profil lancé par le service OpenVPN : les vérifications du mot de passe et TOTP sont perdues.
- La jonction d'un ordinateur au domaine à travers le VPN n'est pas testée.

## Utiliser le VPN

Le profil ne contient aucun paramètre DNS : le serveur le pousse à chaque connexion. Ce que le client en fait dépend du client.

- NetworkManager, OpenVPN Connect, OpenVPN GUI sous Windows et Tunnelblick l'appliquent d'eux-mêmes.
- La commande `openvpn` sous Linux ne modifie pas le résolveur d'elle-même. Exécutez-la avec l'assistant systemd-resolved de votre distribution, par exemple :

      openvpn --config alice@vpn.example.org.ovpn --script-security 2 \
        --up /etc/openvpn/update-systemd-resolved --down /etc/openvpn/update-systemd-resolved --down-pre

Vérifiez depuis le client, une fois connecté, avec `app.example.org` une route HTTP du nœud hub :

1. Le nom donne l'adresse du spoke du nœud.

       resolvectl query app.example.org      # Linux with systemd-resolved
       nslookup app.example.org              # Windows, macOS

   Résultat attendu : `10.8.1.2`. Une adresse publique signifie que le client n'utilise pas le résolveur du VPN.

2. Les paquets passent par le tunnel.

       ip route get 10.8.1.2                 # Linux: dev tun0
       route print                           # Windows: 10.8.1.0 on the VPN adapter

3. Traefik voit l'adresse VPN. Ouvrez l'application : avec « Restrict access from » défini sur le réseau VPN elle répond, sans le VPN elle répond 403.

Si le nom donne toujours l'adresse publique, videz le cache DNS du client (`resolvectl flush-caches`, `ipconfig /flushdns`) et vérifiez que le navigateur n'utilise pas son propre DNS over HTTPS.

## Un hub et ses nœuds

Le hub est l'instance à laquelle les utilisateurs se connectent, avec un seul profil. Chaque autre nœud qui sert des applications exécute une instance avec le rôle « nœud d'un hub », un spoke. Le spoke n'a ni utilisateurs ni port public : il rejoint le hub par le VPN du cluster. Les utilisateurs du hub atteignent alors les applications et le DC Samba de chaque spoke.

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

Le core ne route jamais entre deux zones d'un nœud. Le hub fait donc fonctionner ses deux tunnels dans un espace de noms réseau privé, qui appartient au module, et y route avec ses propres règles nft. Le pare-feu du nœud n'intervient pas. Les règles permettent à un utilisateur d'ouvrir une connexion vers un nœud, et rien d'autre sauf si `full_tunnel` est activé : les utilisateurs ne s'atteignent jamais entre eux, et un nœud n'ouvre jamais de connexion vers un utilisateur.

Le hub ne fait pas de NAT vers les nœuds. Chaque nœud voit la vraie adresse VPN du client, par exemple `10.8.0.5`, et une route HTTP de n'importe quel nœud filtre avec « Restrict access from » défini sur le réseau VPN. Le tun du spoke prend le préfixe des deux réseaux, ici `/23`. Les réponses repartent donc dans le tunnel sans route supplémentaire.

Le hub exécute aussi un spoke pour son propre nœud : depuis l'espace de noms privé, les applications du nœud sont jointes comme celles des autres.

### Adresses

Le lien prend le réseau voisin du réseau VPN, dans le même super-réseau. Avec `10.8.0.0/24` :

| Adresse | Rôle |
|---|---|
| `10.8.0.1` | serveur des utilisateurs et résolveur du hub |
| `10.8.0.2` et au-delà | utilisateurs |
| `10.8.1.1` | serveur de lien du hub |
| `10.8.1.2` | spoke du nœud hub |
| `10.8.1.3` et au-delà | spokes des autres nœuds, dans l'ordre où ils rejoignent le hub |

La validation du hub refuse un réseau VPN dont le super-réseau chevauche un réseau de nœud ou le VPN du cluster. Elle refuse aussi un réseau dont le voisin est public : le voisin de `192.168.0.0/16` est `192.169.0.0/16`.

### DNS

Le résolveur du hub répond à chaque nom d'application avec l'adresse du spoke du nœud qui la sert. Quand un spoke ouvre son DC Samba, le realm est transmis au DC, et le hub pousse une route vers l'adresse du DC par ce nœud.

Les noms viennent des routes réelles de chaque Traefik, lues avec `list-routes`. L'ensemble des hôtes de Traefik garde le nom d'une route déplacée vers un autre nœud. Il enverrait donc les utilisateurs vers un nœud sans cette route. Quand un nom a une route sur deux nœuds, le nœud du hub l'emporte : il s'agit d'une mauvaise configuration ou d'un clonage en cours. Le hub n'en avertit donc pas.

Le hub résout à nouveau les noms sur trois événements. `hosts-changed` vient de Traefik quand son ensemble d'hôtes change. `module-removed` survient à la fin d'un déplacement, un clonage ou une restauration avec remplacement, qui laissent l'ensemble d'hôtes inchangé : les routes du module retiré sont écartées, car Traefik peut encore les lister un instant. `spoke-changed` vient d'un nœud du hub quand ses paramètres sont enregistrés ou que ses adresses changent : le hub relit dans l'environnement du nœud s'il partage son DC Samba, seul endroit où c'est défini, et pousse ou retire la route vers le DC. Le core ne copie l'environnement dans Redis qu'à la fin d'une action. Le nœud écrit donc `OVPN_EXPOSE_SAMBA` et `OVPN_EXPOSE_SSH` dans le Redis du leader avant de publier, et le hub lit ses propres valeurs depuis son environnement. Un seul enregistrement suffit. Il lit aussi les adresses du nœud, voir [Adresses des nœuds](#adresses-des-nœuds). `module-added` est inutile ici, le nouveau module n'a pas encore de route.

### Rejoindre un hub

Aucune instance n'a de droits sur une autre. Un nœud n'écrit que ses propres clés dans Redis : son environnement, et `spoke-changed` sur son propre canal d'événements. Un hub publie `hub-changed` sur son propre canal. Un droit comme `roadwarrior@any` correspond aussi à l'instance elle-même et remplace son rôle `selfadm` : la restauration et le clonage ne pourraient plus appeler `configure-module`. L'administrateur, ou l'interface du nœud, porte la requête :

1. `request-spoke-certificate` sur le nœud crée sa clé, une seule fois, et renvoie une requête de certificat. La clé ne quitte jamais le nœud.
2. `add-spoke` sur le hub la signe avec l'autorité de certification du lien, distincte de celle des utilisateurs, et renvoie l'adresse du nœud.
3. `configure-module` sur le nœud prend cette réponse comme `join`.

Le nœud garde la réponse dans sa sauvegarde. Une restauration ou un nouvel enregistrement ne demande donc pas de nouvelle jonction. Le hub et ses nœuds se reconnaissent par l'uuid du module : une restauration sur place change l'identifiant du module, jamais l'uuid. Un spoke suit son hub quand celui-ci se déplace : son client se termine quand le hub ne répond plus, et lit l'adresse et le port du hub sur le VPN du cluster à son démarrage suivant. Un hub cloné avec un nouvel uuid oblige les nœuds à rejoindre à nouveau. Un nœud cloné avec un nouvel uuid abandonne la jonction qu'il a copiée, pour ne pas prendre le lien de son original : faites-le rejoindre à nouveau depuis ses paramètres. Un nœud restauré avant son hub reste arrêté. Un hub publie `hub-changed` à chaque enregistrement, et le nœud démarre alors.

`remove-spoke` sur le hub révoque le certificat d'un nœud et met fin à son lien via la socket de gestion du serveur de lien. Le serveur de lien lit la nouvelle liste de révocation à la connexion suivante. Le nœud continue d'essayer jusqu'à ce que son rôle change.

### Les actions sur les nœuds gardent les utilisateurs connectés

L'administrateur travaille souvent à travers le VPN. `add-spoke`, `remove-spoke` et les événements ne redémarrent donc jamais le serveur des utilisateurs : les nouvelles routes et les nouveaux domaines s'appliquent à la prochaine session de chaque client. Seul le serveur de lien redémarre, quand la route vers un DC Samba change. Le serveur des utilisateurs ne redémarre que quand `configure-module` modifie ses propres paramètres. Un enregistrement du hub conserve le certificat du spoke de son nœud tant qu'il est valide. Le lien de ce nœud reste donc établi.

### Débit

Un paquet traverse trois processus OpenVPN, le serveur des utilisateurs, le serveur de lien et le spoke, et deux traductions pasta. Sur des VM de test, un client a atteint environ 300 Mbit/s vers un autre nœud, en HTTP, HTTPS et SMB, contre environ 880 Mbit/s pour un serveur OpenVPN sur le réseau de l'hôte. Les applications du nœud hub empruntent le même chemin. Le DCO du noyau réduirait ce coût, mais un module rootless ne peut pas ajouter de pair DCO.

## Clonage et déplacement

Un clonage ou un déplacement copie la PKI, les comptes, les secrets des authentificateurs et l'historique. La nouvelle instance crée son propre tun et sa propre zone sur le nœud cible, et un hub son port public. Les profils gardent l'ancien hôte. Ils fonctionnent à nouveau une fois que le nom d'hôte pointe vers le nouveau nœud, ou après un nouveau téléchargement si l'hôte était une adresse IP. Tant que l'instance d'origine fonctionne encore sur le même nœud, la copie ne peut pas prendre le même port et le même réseau, et elle reste arrêtée jusqu'à la suppression de l'originale.
