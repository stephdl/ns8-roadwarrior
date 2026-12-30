# Guide de l'utilisateur

[English](../user-guide.md) · **Français** · [Español](../es/user-guide.md) · [Italiano](../it/user-guide.md) · [Deutsch](../de/user-guide.md)

Ce guide s'adresse aux personnes qui utilisent le VPN pour accéder aux applications de leur
entreprise depuis chez elles ou en déplacement. Votre administrateur vous donne un fichier
`.ovpn`, par exemple `john@vpn.example.org.ovpn`, et vous indique si vous avez aussi besoin de
votre mot de passe et d'une application d'authentification. Il vous indique aussi si tout votre
trafic passe par le VPN.

## Ce que fait le VPN

```mermaid
flowchart LR
    L["Your computer<br/>or phone"] -- "VPN tunnel" --> C["Company servers<br/>web apps, shares"]
    L -- "as usual, outside the VPN" --> I["Internet, your home network"]
```

Par défaut, le VPN ne transporte que le trafic vers les serveurs de l'entreprise. Votre
navigation web, votre imprimante et le reste de votre réseau domestique restent en dehors du
tunnel, comme sans le VPN.

Votre administrateur peut aussi envoyer tout votre trafic par le VPN. Votre navigation web sort
alors depuis le serveur de l'entreprise, et vos requêtes DNS vont au résolveur de l'entreprise.
La commande `openvpn` sous Linux demande une option de plus pour le DNS, voir ci-dessous. Les
sites qui n'ont qu'une adresse IPv6 ne s'ouvrent pas, et les sites qui ont les deux s'ouvrent en
IPv4. Votre imprimante et votre réseau domestique restent en dehors du tunnel.

Votre administrateur peut aussi laisser votre trafic Internet en dehors du VPN, même quand les
autres l'envoient par le VPN. Faites alors comme lorsque seul le trafic de l'entreprise passe par
le VPN : sous Linux avec NetworkManager, définissez l'option `never-default` présentée plus bas,
sinon vous n'avez pas Internet tant que le VPN est actif. Si votre administrateur change cela
pour vous, le VPN s'arrête. Modifiez l'option, puis reconnectez-vous.

Quand votre administrateur active ou désactive cela :

- téléchargez à nouveau votre profil ;
- sous Linux avec NetworkManager, modifiez l'option `never-default` comme indiqué plus bas, puis
  désactivez et réactivez le VPN. Sinon votre trafic sort en dehors du VPN.

Avec tout votre trafic dans le VPN, ces systèmes n'ont pas été testés : Windows, macOS,
téléphones et tablettes. NetworkManager n'a pas été testé sur un vrai poste de bureau. Signalez à
votre administrateur si un site ou une application de l'entreprise ne s'ouvre pas.

Votre administrateur peut aussi ouvrir certains réseaux de l'entreprise, par exemple une
imprimante ou un NAS. Si votre réseau domestique utilise les mêmes adresses que l'un d'eux, vous
n'atteignez que l'un des deux. Quand votre administrateur modifie ces réseaux et que vous êtes
sous Linux avec NetworkManager, désactivez et réactivez le VPN. Sinon votre trafic pourra ensuite
sortir en dehors du VPN.

Le fichier `.ovpn` est votre clé. Gardez-le privé, ne l'envoyez par email à personne. Si vous
perdez l'ordinateur qui le contient, prévenez votre administrateur : il le bloquera et vous en
donnera un nouveau.

## Installer le client et importer le fichier

Utilisez un client OpenVPN de version 2.6 ou plus récente. Une version plus ancienne se connecte,
mais peut ne pas trouver les noms de l'entreprise.

### Windows

Avec **OpenVPN Connect**, depuis [openvpn.net/client](https://openvpn.net/client/) :

1. Installez-le et ouvrez-le.
2. Choisissez **Import Profile** (importer un profil), puis **Upload File** (envoyer un fichier),
   et sélectionnez votre fichier `.ovpn`.
3. Cliquez sur **Connect** (se connecter).

Ou avec **OpenVPN GUI**, le client communautaire, depuis
[openvpn.net/community-downloads](https://openvpn.net/community-downloads/) :

1. Installez-le. Une icône avec un cadenas apparaît dans la zone de notification, à côté de
   l'horloge.
2. Faites un clic droit sur l'icône, choisissez **Importer fichier…**, et sélectionnez votre
   fichier `.ovpn`. Vous pouvez aussi copier le fichier dans
   `C:\Users\<you>\OpenVPN\config\`.
3. Faites un clic droit sur l'icône, puis **Se connecter**. L'icône devient verte quand le VPN est
   actif.

### Linux avec NetworkManager

La plupart des bureaux, comme GNOME ou KDE, utilisent NetworkManager. Installez d'abord son
greffon OpenVPN :

```sh
sudo dnf install NetworkManager-openvpn-gnome        # Fedora, Rocky Linux
sudo apt install network-manager-openvpn-gnome       # Debian, Ubuntu
```

Importez le fichier :

```sh
nmcli connection import type openvpn file john@vpn.example.org.ovpn
```

Si seul le trafic de l'entreprise passe par le VPN, demandez à NetworkManager de laisser le reste
en dehors. C'est aussi le cas quand votre administrateur laisse votre propre trafic Internet en
dehors du VPN. Sans cela, il envoie tout dans le VPN et vous perdez Internet :

```sh
nmcli connection modify "john@vpn.example.org" ipv4.never-default yes ipv6.never-default yes
```

Dans les paramètres graphiques, la même option est **N'utiliser cette connexion que pour les
ressources sur ce réseau**, dans les onglets IPv4 et IPv6 de la connexion.

Si tout votre trafic passe par le VPN, ne définissez pas cette option. Si vous l'avez définie
auparavant, retirez-la, sinon votre trafic sort en dehors du VPN. Quand votre administrateur
désactive cela à nouveau, définissez-la de nouveau :

```sh
nmcli connection modify "john@vpn.example.org" ipv4.never-default no ipv6.never-default no
```

Connectez-vous depuis le menu réseau du bureau, ou avec :

```sh
nmcli connection up "john@vpn.example.org" --ask
```

Après que votre administrateur a modifié le paramètre, NetworkManager affiche le VPN comme
connecté, mais les applications de l'entreprise ne s'ouvrent pas et votre trafic sort en dehors
du VPN. Après une longue coupure du serveur VPN, il peut aussi rester connecté alors que plus
rien ne fonctionne. Dans les deux cas, désactivez et réactivez le VPN.

Si les paramètres de GNOME refusent le fichier, demandez l'archive à votre administrateur. Elle
contient le même profil avec les clés dans des fichiers séparés : importez
`john@vpn.example.org-separate-files.ovpn`, après l'avoir décompressée.

### Linux avec la commande openvpn

La commande `openvpn` ne configure pas le DNS de l'entreprise d'elle-même. Utilisez l'assistant
systemd-resolved de votre distribution. Sur Debian et Ubuntu, il est fourni par le paquet
`openvpn-systemd-resolved` :

```sh
sudo openvpn --config john@vpn.example.org.ovpn --script-security 2 \
  --up /etc/openvpn/update-systemd-resolved --down /etc/openvpn/update-systemd-resolved --down-pre
```

Arrêtez le VPN avec Ctrl+C.

Si tout votre trafic passe par le VPN, ajoutez aussi `--dhcp-option DOMAIN-ROUTE .` à la
commande. Sans cela, systemd-resolved peut continuer d'interroger vos autres résolveurs.

Si IPv6 est désactivé sur votre système Linux, la commande s'arrête avec `Linux can't add IPv6 to
interface tun0` quand tout votre trafic passe par le VPN. Ajoutez cette option à la commande :

```sh
--pull-filter ignore ifconfig-ipv6
```

Retirez cette option si vous réactivez IPv6 : avec elle, votre trafic IPv6 sort en dehors du VPN.

Après une longue coupure du serveur VPN, la commande se reconnecte d'elle-même. Avec tout votre
trafic dans le VPN, il faut pour cela un profil téléchargé après que votre administrateur a
activé l'option.

### macOS

Avec **Tunnelblick**, depuis [tunnelblick.net](https://tunnelblick.net/) :

1. Installez-le.
2. Double-cliquez sur votre fichier `.ovpn`. Tunnelblick demande à installer la configuration.
   Choisissez **Moi seulement**.
3. Cliquez sur l'icône Tunnelblick dans la barre des menus, puis sur
   **Connecter john@vpn.example.org**.

Ou avec **OpenVPN Connect**, depuis [openvpn.net/client](https://openvpn.net/client/), comme sous
Windows.

### Téléphones et tablettes

Installez **OpenVPN Connect** depuis l'App Store ou Google Play. Envoyez le fichier `.ovpn` sur
le téléphone par un moyen sûr, puis ouvrez-le avec OpenVPN Connect, ou importez-le depuis
l'application avec **Upload File** (envoyer un fichier).

## Se connecter

Avec un certificat uniquement, le client se connecte immédiatement.

Avec un mot de passe, le client demande votre nom d'utilisateur et le mot de passe de votre
compte d'entreprise. Utilisez votre nom d'utilisateur, par exemple `john`, et non votre adresse
email.

```mermaid
sequenceDiagram
    participant Y as You
    participant C as VPN client
    participant S as VPN server
    Y->>C: Connect
    C->>Y: user name and password?
    Y->>C: john, password
    C->>S: certificate, user name, password
    S-->>C: Authenticator code?
    C->>Y: Authenticator code?
    Y->>C: 6 digits from the app
    C->>S: code
    S-->>C: connected
```

Quand votre compte a un authentificateur, une seconde fenêtre affiche la demande **Authenticator code**
(code de l'authentificateur). Ouvrez votre application d'authentification et saisissez les 6
chiffres qu'elle affiche pour le VPN. Vous avez 3 minutes. Un code erroné vous renvoie au mot de
passe.

N'ajoutez pas le code après le mot de passe : le client le demande dans sa propre fenêtre.

Une fois connecté, une courte coupure réseau ne vous oblige pas à vous authentifier à nouveau, pendant 12 heures.

Pour configurer l'application d'authentification, votre administrateur vous montre un QR code sur
son écran. Scannez-le avec une application comme FreeOTP, Aegis ou Google Authenticator, puis
lisez-lui le code qu'elle affiche.

## Vérifier la connexion

Une fois connecté, ouvrez une application de l'entreprise dans votre navigateur, avec son adresse
habituelle. Si elle s'ouvre, le VPN fonctionne.

Si elle ne s'ouvre pas, vérifiez que son nom passe par le VPN. Remplacez `app.example.org` par
l'adresse de l'application :

```sh
nslookup app.example.org            # Windows, macOS
resolvectl query app.example.org    # Linux
```

La réponse doit être une adresse privée, comme `10.8.1.2`. Une adresse publique signifie que
l'ordinateur n'utilise pas le DNS du VPN. Dans ce cas :

1. Déconnectez-vous puis reconnectez-vous.
2. Videz le cache DNS : `ipconfig /flushdns` sous Windows, `resolvectl flush-caches` sous Linux,
   `sudo dscacheutil -flushcache` sous macOS.
3. Vérifiez que votre navigateur n'utilise pas son propre DNS sécurisé, souvent dans les
   paramètres de confidentialité.
4. Sous Linux, vérifiez que vous utilisez NetworkManager ou l'assistant systemd-resolved, comme
   ci-dessus.

## En cas d'échec

| Vous constatez | À faire |
| --- | --- |
| Le client ne se connecte jamais, il réessaie | Vérifiez votre accès Internet. Votre réseau bloque peut-être l'UDP : essayez-en un autre, ou prévenez votre administrateur |
| Échec de l'authentification | Vérifiez votre nom d'utilisateur et votre mot de passe. Votre compte est peut-être désactivé ou expiré : demandez à votre administrateur |
| Le code est refusé | Vérifiez l'heure de votre téléphone : elle doit être exacte. Utilisez un nouveau code, chacun ne fonctionne qu'une fois |
| Connecté, mais pas d'Internet | Sous Linux, si seul le trafic de l'entreprise passe par le VPN, ou si votre trafic Internet reste en dehors, définissez l'option de NetworkManager ci-dessus |
| Connecté, mais le trafic sort en dehors du VPN | Sous Linux, si tout votre trafic passe par le VPN, retirez l'option de NetworkManager ci-dessus |
| Après un changement du paramètre, le web fonctionne mais les applications de l'entreprise ne s'ouvrent pas | Votre trafic sort en dehors du VPN. Désactivez et réactivez le VPN |
| Une imprimante ou un NAS de l'entreprise ne répond pas | Votre réseau domestique utilise peut-être les mêmes adresses. Prévenez votre administrateur |
| Après une coupure, plus rien ne fonctionne | Désactivez et réactivez le VPN. Avec tout le trafic dans le VPN, téléchargez à nouveau votre profil |
| `Linux can't add IPv6 to interface tun0` | IPv6 est désactivé sur votre système : ajoutez l'option de la commande openvpn ci-dessus |
| `TLS handshake failed` | Votre réseau bloque peut-être le VPN, ou le serveur ne répond pas : essayez un autre réseau. Si l'échec persiste, votre application VPN est peut-être trop ancienne pour ce VPN : mettez-la à jour. Sinon demandez à votre administrateur |
| Connecté, mais l'application ne s'ouvre pas | Suivez les vérifications ci-dessus |

Donnez à votre administrateur l'heure de l'échec : il en voit la raison dans votre historique des
connexions.
