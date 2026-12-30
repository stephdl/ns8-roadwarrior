# ns8-roadwarrior

[English](README.md) · **Français** · [Español](README.es.md) · [Italiano](README.it.md) · [Deutsch](README.de.md)

Serveur OpenVPN road warrior pour [NethServer 8](https://github.com/NethServer/ns8-core).
Les utilisateurs distants accèdent au cluster de n'importe où : aux applications web de chaque
nœud via Traefik et, quand un nœud l'autorise, à ses partages Samba et à son SSH. Une
application web peut rester fermée à Internet et ouverte aux seuls utilisateurs du VPN.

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

Les utilisateurs se connectent à un seul nœud, le hub. Les autres nœuds rejoignent le hub et on
y accède de la même façon. Par défaut, seul le cluster passe par le tunnel : Internet et le
réseau domestique de l'utilisateur restent en dehors. Avec `full_tunnel` activé, le trafic
Internet des utilisateurs passe aussi par le hub et sort avec l'adresse du nœud hub. Avec
`lan_access` activé, les utilisateurs joignent aussi les réseaux de `lan_networks` derrière le
nœud hub, par exemple une imprimante ou un NAS.

Chaque compte reçoit un certificat dans un profil `.ovpn`. En mode mot de passe, l'utilisateur
saisit aussi le mot de passe du domaine utilisateur, et le code d'une application
d'authentification quand le compte en a une. Un compte peut avoir une date de fin : à partir de
ce moment il est refusé, et sa session ouverte est fermée. Chaque compte peut être tenu à
l'écart d'Internet ou du réseau local du hub, et accède toujours aux applications.

## Documentation

- [Guide de l'administrateur](docs/fr/admin-guide.md) : pour l'administrateur NS8. Installation,
  hub et nœuds, paramètres, comptes, authentificateur, DNS, cluster-admin, sauvegarde,
  dépannage.
- [Guide de l'utilisateur](docs/fr/user-guide.md) : pour les utilisateurs du VPN. Installer le
  client sur Windows, Linux, macOS ou un téléphone, importer le fichier `.ovpn`, se connecter,
  vérifier.
- [Fonctionnement du réseau](docs/fr/network.md) : le trajet d'un paquet, la connexion, les
  destinations possibles des paquets, le DNS, le hub et ses nœuds.

## Démarrage rapide

Le module nécessite le core NethServer 8 3.26.0 ou ultérieur, sur Rocky Linux 9 ou Debian 13.

```sh
add-module ghcr.io/stephdl/roadwarrior:latest 1
```

La commande renvoie le nom de l'instance, par exemple `roadwarrior1`. Remplissez ensuite la page
Paramètres, ou exécutez :

```sh
api-cli run module/roadwarrior1/configure-module --data '{"host": "vpn.example.org", "port": 1194, "network": "10.8.0.0/24", "auth_mode": "certificate"}'
```

Ouvrez le port UDP sur votre routeur, vers le nœud. Créez un compte dans la page Comptes,
téléchargez son profil et donnez-le à l'utilisateur avec le
[guide de l'utilisateur](docs/fr/user-guide.md).

## Limites connues

- Une instance par nœud. Ses utilisateurs se connectent à un seul hub par VPN.
- Le VPN n'atteint que les nœuds. Internet nécessite `full_tunnel` activé, et le LAN du nœud hub
  `lan_access` activé avec un réseau dans `lan_networks`. Le LAN derrière un autre nœud n'est
  jamais atteint.
- Les appareils du LAN voient l'adresse du nœud hub, pas celle de l'utilisateur. Un nœud du
  cluster qui n'est pas un nœud de ce hub est joint comme n'importe quel ordinateur du LAN, SSH
  compris.
- Une session NetworkManager ouverte pendant que `lan_access` ou `lan_networks` change perd ses
  routes du tunnel à sa prochaine reconnexion : l'utilisateur désactive puis réactive le VPN.
- IPv4 uniquement. Avec `full_tunnel` activé, les clients refusent IPv6, qui ne fuit donc pas
  hors du tunnel.
- Avec `full_tunnel` activé, les utilisateurs ont besoin d'un nouveau profil pour revenir d'eux-mêmes
  après une longue coupure. Windows, macOS et les téléphones ne sont pas testés avec cette option,
  NetworkManager seulement dans un conteneur.
- Une session NetworkManager ouverte pendant que `full_tunnel` change perd ses routes du tunnel :
  l'utilisateur désactive puis réactive le VPN.
- `host`, `port`, `network` et `auth_mode` ne peuvent pas changer tant que des comptes existent.
- L'authentificateur est configuré par l'administrateur, avec l'utilisateur, depuis la page
  Comptes.
- En mode certificat, le profil seul donne l'accès. Envoyez-le par un canal sûr.

## Tests

Les tests unitaires de [tests/unit/](tests/unit/) vérifient la logique du module en quelques
secondes. Ils ne nécessitent que podman, et la CI les exécute avant chaque construction d'image :

```sh
tests/unit/run.sh
```

`tests/unit/run.sh ui` n'exécute que les tests du code du navigateur, `server` ceux des scripts
du serveur, et `shell` exécute shellcheck.

Les tests Robot Framework de [tests/](tests/) installent le module, puis connectent de vrais
clients OpenVPN depuis le nœud : mode certificat, mode mot de passe avec un authentificateur,
sauvegarde et restauration. Une suite UI prend des captures d'écran. La dernière suite supprime le
module.

La CI les exécute dans une machine virtuelle QEMU avec le workflow partagé de
[ns8-github-actions](https://github.com/NethServer/ns8-github-actions), après chaque
construction d'image.

## Traductions

L'interface est traduite en anglais, français, italien, allemand, espagnol, portugais, portugais
du Brésil et basque, dans `ui/public/i18n/<lang>/translation.json`. Ce README et les pages de
`docs/` sont traduits en français, espagnol, italien et allemand, dans `README.<lang>.md` et
`docs/<lang>/`.
