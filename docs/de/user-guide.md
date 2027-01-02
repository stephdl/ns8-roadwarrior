# Benutzerhandbuch

[English](../user-guide.md) · [Français](../fr/user-guide.md) · [Español](../es/user-guide.md) · [Italiano](../it/user-guide.md) · **Deutsch**

Dieses Handbuch ist für die Personen, die das VPN nutzen, um die Apps ihrer Firma von zu Hause
oder unterwegs zu erreichen. Ihr Administrator gibt Ihnen eine `.ovpn`-Datei, zum Beispiel
`john@vpn.example.org.ovpn`, und sagt Ihnen, ob Sie zusätzlich Ihr Passwort und eine
Authenticator-App benötigen. Er sagt Ihnen auch, ob Ihr gesamter Verkehr durch das VPN geht.

## Was das VPN tut

```mermaid
flowchart LR
    L["Your computer<br/>or phone"] -- "VPN tunnel" --> C["Company servers<br/>web apps, shares"]
    L -- "as usual, outside the VPN" --> I["Internet, your home network"]
```

Standardmäßig überträgt das VPN nur den Verkehr zu den Firmenservern. Ihr Surfen im Web, Ihr
Drucker und der Rest Ihres Heimnetzes bleiben außerhalb des Tunnels.

Die Adresse einer Firmen-Website bleibt gleich. Mit verbundenem VPN öffnet sie sich durch den
Tunnel. Ohne VPN öffnet sie sich über das Internet, außer wenn Ihr Administrator sie dem VPN
vorbehält.

Ihr Administrator kann das ändern:

- **Ihr gesamter Verkehr geht durch das VPN.** Ihr Surfen im Web geht vom Firmenserver aus, und Ihre
  DNS-Anfragen gehen an den Resolver der Firma. Websites, die nur eine IPv6-Adresse haben, öffnen
  sich nicht, und Websites mit beiden öffnen sich über IPv4. Ihr Drucker und Ihr Heimnetz bleiben
  außerhalb des Tunnels. Sagen Sie Ihrem Administrator Bescheid, wenn sich eine Website oder eine
  Firmen-App nicht öffnet.
- **Sie behalten Ihre eigene Internetverbindung**, selbst wenn die anderen ihren gesamten Verkehr
  durch das VPN leiten. Sie sind dann im Standardfall. Wenn Ihr Administrator dies für Sie ändert,
  kann die VPN-Verbindung abbrechen: Verbinden Sie sich dann erneut. Bricht sie nicht ab, schalten
  Sie das VPN aus und wieder ein, die Änderung wirkt erst dann.
- **Sie erreichen auch einige Netzwerke der Firma**, zum Beispiel einen Drucker oder ein NAS.
  Wenn Ihr Heimnetz dieselben Adressen wie eines davon verwendet, erreichen Sie nur eines der
  beiden.

Wenn Ihr Administrator das erste ein- oder ausschaltet, laden Sie Ihr Profil erneut herunter.
Unter Linux mit NetworkManager erfordert jede Änderung eine Handlung von Ihnen: siehe
[Nach einer Änderung](#nach-einer-änderung-durch-ihren-administrator).

Die `.ovpn`-Datei ist Ihr Schlüssel. Halten Sie sie geheim, senden Sie sie niemandem per
E-Mail. Wenn Sie den Computer verlieren, auf dem sie liegt, sagen Sie Ihrem Administrator
Bescheid: Er sperrt sie und gibt Ihnen eine neue.

## Den Client installieren und die Datei importieren

Verwenden Sie einen OpenVPN-Client ab Version 2.6. Ein älterer verbindet sich, findet aber
möglicherweise die Firmennamen nicht.

### Windows

Mit **OpenVPN Connect**, von [openvpn.net/client](https://openvpn.net/client/):

1. Installieren und öffnen Sie es.
2. Wählen Sie **Import Profile** (Profil importieren), dann **Upload File** (Datei hochladen),
   und wählen Sie Ihre `.ovpn`-Datei.
3. Klicken Sie auf **Connect** (Verbinden).

Oder mit **OpenVPN GUI**, dem Community-Client, von
[openvpn.net/community-downloads](https://openvpn.net/community-downloads/):

1. Installieren Sie ihn. Im Infobereich neben der Uhr erscheint ein Symbol mit einem
   Vorhängeschloss.
2. Klicken Sie mit der rechten Maustaste auf das Symbol, wählen Sie **Datei importieren…** und
   wählen Sie Ihre `.ovpn`-Datei. Sie können die Datei auch nach
   `C:\Users\<you>\OpenVPN\config\` kopieren.
3. Klicken Sie mit der rechten Maustaste auf das Symbol, dann auf **Verbinden**. Das Symbol
   wird grün, wenn das VPN steht.

### Linux mit NetworkManager

Die meisten Desktops, wie GNOME oder KDE, verwenden NetworkManager. Installieren Sie zuerst
sein OpenVPN-Plugin:

```sh
sudo dnf install NetworkManager-openvpn-gnome        # Fedora, Rocky Linux
sudo apt install network-manager-openvpn-gnome       # Debian, Ubuntu
```

Importieren Sie die Datei:

```sh
nmcli connection import type openvpn file john@vpn.example.org.ovpn
```

Wenn die GNOME-Einstellungen die Datei ablehnen, bitten Sie Ihren Administrator um das Archiv.
Entpacken Sie es und importieren Sie `john@vpn.example.org-separate-files.ovpn`: Es ist
dasselbe Profil mit den Schlüsseln als separate Dateien.

Teilen Sie dann NetworkManager mit, wohin Ihr Internetverkehr geht, mit der Option
`never-default`.

Wenn nur der Verkehr der Firma durch das VPN geht, setzen Sie sie auf `yes`. Sonst verlieren Sie das
Internet:

```sh
nmcli connection modify "john@vpn.example.org" ipv4.never-default yes ipv6.never-default yes
```

Wenn Ihr gesamter Verkehr durch das VPN geht, setzen Sie sie auf `no`. Mit `yes` verlässt Ihr
Verkehr das Gerät außerhalb des VPN:

```sh
nmcli connection modify "john@vpn.example.org" ipv4.never-default no ipv6.never-default no
```

Nach einem Import ist `never-default` `no`. In den grafischen Einstellungen heißt dieselbe Option
**Diese Verbindung nur für Ressourcen in deren Netzwerk verwenden**, in den Reitern IPv4 und IPv6
der Verbindung.

Verbinden Sie sich über das Netzwerkmenü des Desktops oder mit:

```sh
nmcli connection up "john@vpn.example.org" --ask
```

#### Nach einer Änderung durch Ihren Administrator

1. Wenn Ihr gesamter Verkehr jetzt durch das VPN geht, oder nicht mehr, setzen Sie
   `never-default` wie oben.
2. Schalten Sie das VPN aus und wieder ein. Tun Sie das auch, wenn sich die Firmennetzwerke
   ändern, die Sie erreichen.

Bis dahin kann NetworkManager das VPN als verbunden anzeigen, während sich die Firmen-Apps nicht
öffnen und Ihr Verkehr das Gerät außerhalb des VPN verlässt.

Nach einem langen Ausfall des VPN-Servers kann es auch verbunden bleiben, ohne dass irgendetwas
funktioniert. Schalten Sie das VPN aus und wieder ein.

### Linux mit dem Befehl openvpn

Der Befehl `openvpn` setzt das DNS der Firma nicht von selbst. Verwenden Sie das
systemd-resolved-Hilfsprogramm Ihrer Distribution. Unter Debian und Ubuntu ist es im Paket
`openvpn-systemd-resolved` enthalten:

```sh
sudo openvpn --config john@vpn.example.org.ovpn --script-security 2 \
  --up /etc/openvpn/update-systemd-resolved --down /etc/openvpn/update-systemd-resolved --down-pre
```

Beenden Sie das VPN mit Strg+C.

Wenn Ihr gesamter Verkehr durch das VPN geht, fügen Sie dem Befehl außerdem
`--dhcp-option DOMAIN-ROUTE .` hinzu. Ohne diese Option kann systemd-resolved weiterhin Ihre
anderen Resolver fragen.

Wenn IPv6 auf Ihrem Linux-System ausgeschaltet ist, bricht der Befehl mit
`Linux can't add IPv6 to interface tun0` ab, wenn Ihr gesamter Verkehr durch das VPN geht. Fügen Sie dem Befehl
diese Option hinzu:

```sh
--pull-filter ignore ifconfig-ipv6
```

Entfernen Sie diese Option, wenn Sie IPv6 wieder einschalten: Mit ihr verlässt Ihr
IPv6-Verkehr das Gerät außerhalb des VPN.

Nach einem langen Ausfall des VPN-Servers verbindet sich der Befehl von selbst wieder. Mit
Ihrem gesamten Verkehr im VPN ist dafür ein Profil nötig, das heruntergeladen wurde, nachdem
Ihr Administrator die Option eingeschaltet hat.

### macOS

Mit **Tunnelblick**, von [tunnelblick.net](https://tunnelblick.net/):

1. Installieren Sie es.
2. Doppelklicken Sie auf Ihre `.ovpn`-Datei. Tunnelblick fragt, ob die Konfiguration
   installiert werden soll. Wählen Sie **Nur für diesen
   Benutzer**.
3. Klicken Sie auf das Tunnelblick-Symbol in der Menüleiste, dann auf
   **„john@vpn.example.org“ verbinden**.

Oder mit **OpenVPN Connect**, von [openvpn.net/client](https://openvpn.net/client/), wie unter
Windows.

### Telefone und Tablets

Installieren Sie **OpenVPN Connect** aus dem App Store oder von Google Play. Übertragen Sie die
`.ovpn`-Datei auf sichere Weise auf das Telefon und öffnen Sie sie dann mit OpenVPN Connect,
oder importieren Sie sie aus der App heraus mit **Upload File**.

## Anmelden

Nur mit einem Zertifikat verbindet sich der Client sofort.

Mit einem Passwort fragt der Client nach Ihrem Benutzernamen und dem Passwort Ihres
Firmenkontos. Verwenden Sie Ihren Benutzernamen, zum Beispiel `john`, nicht Ihre
E-Mail-Adresse.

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

Wenn Ihr Konto einen Authenticator hat, fragt ein zweites Fenster nach dem **Authenticator
code** (Authenticator-Code). Öffnen Sie Ihre Authenticator-App und geben Sie die 6 Ziffern ein,
die sie für das VPN anzeigt. Sie haben 3 Minuten Zeit. Ein falscher Code schickt Sie zurück zum
Passwort.

Hängen Sie den Code nicht an das Passwort an: Der Client fragt in einem eigenen Fenster danach.

Sobald Sie verbunden sind, werden Sie bei einer kurzen Netzunterbrechung 12 Stunden lang nicht
erneut gefragt.

Um die Authenticator-App einzurichten, zeigt Ihnen Ihr Administrator einen QR-Code auf seinem
Bildschirm. Scannen Sie ihn mit einer App wie FreeOTP, Aegis oder Google Authenticator und
lesen Sie ihm dann den angezeigten Code vor.

## Die Verbindung prüfen

Öffnen Sie nach dem Verbinden eine App der Firma in Ihrem Browser, mit ihrer gewohnten Adresse.
Wenn sie sich öffnet, funktioniert das VPN.

Wenn sie sich nicht öffnet, prüfen Sie, ob ihr Name über das VPN läuft. Ersetzen Sie
`app.example.org` durch die Adresse der App:

```sh
nslookup app.example.org            # Windows, macOS
resolvectl query app.example.org    # Linux
```

Die Antwort sollte eine private Adresse sein, zum Beispiel `10.8.1.2`. Eine öffentliche Adresse
bedeutet, dass der Computer das VPN-DNS nicht verwendet. Dann:

1. Trennen Sie die Verbindung und verbinden Sie sich erneut.
2. Leeren Sie den DNS-Cache: `ipconfig /flushdns` unter Windows, `resolvectl flush-caches`
   unter Linux, `sudo dscacheutil -flushcache` unter macOS.
3. Prüfen Sie, dass Ihr Browser nicht sein eigenes sicheres DNS verwendet, oft in den
   Datenschutzeinstellungen.
4. Prüfen Sie unter Linux, dass Sie NetworkManager oder das systemd-resolved-Hilfsprogramm
   verwenden, wie oben.

## Wenn es nicht funktioniert

| Sie sehen | Tun Sie |
| --- | --- |
| Der Client verbindet sich nie, er versucht es immer wieder | Prüfen Sie Ihr Internet. Ihr Netzwerk blockiert möglicherweise UDP: Versuchen Sie ein anderes, oder sagen Sie Ihrem Administrator Bescheid |
| Authentication failed (Authentifizierung fehlgeschlagen) | Prüfen Sie Ihren Benutzernamen und Ihr Passwort. Ihr Konto kann deaktiviert oder abgelaufen sein: Fragen Sie Ihren Administrator |
| Der Code wird abgelehnt | Prüfen Sie die Uhrzeit Ihres Telefons: Sie muss stimmen. Verwenden Sie einen neuen Code, jeder funktioniert nur einmal |
| Verbunden, aber kein Internet | Unter Linux: Wenn nur der Firmenverkehr durch das VPN geht oder Ihr Internetverkehr außerhalb davon bleibt, setzen Sie `never-default` auf `yes`, wie oben |
| Verbunden, aber der Verkehr verlässt das Gerät außerhalb des VPN | Unter Linux: Wenn Ihr gesamter Verkehr durch das VPN geht, setzen Sie `never-default` auf `no`, wie oben |
| Nach einer Änderung der Einstellung funktioniert das Web, aber die Firmen-Apps öffnen sich nicht | Ihr Verkehr verlässt das Gerät außerhalb des VPN. Schalten Sie das VPN aus und wieder ein |
| Ein Drucker oder NAS der Firma antwortet nicht | Ihr Heimnetz verwendet möglicherweise dieselben Adressen. Sagen Sie Ihrem Administrator Bescheid |
| Nach einem Ausfall funktioniert nichts | Schalten Sie das VPN aus und wieder ein. Mit dem gesamten Verkehr im VPN laden Sie Ihr Profil erneut herunter |
| `Linux can't add IPv6 to interface tun0` | IPv6 ist auf Ihrem System ausgeschaltet: Fügen Sie die oben genannte Option des Befehls openvpn hinzu |
| `TLS handshake failed` | Ihr Netzwerk blockiert möglicherweise das VPN, oder der Server antwortet nicht: Versuchen Sie ein anderes Netzwerk. Wenn es weiterhin fehlschlägt, ist Ihre VPN-App möglicherweise zu alt für dieses VPN: Aktualisieren Sie sie. Sonst fragen Sie Ihren Administrator |
| Verbunden, aber die App öffnet sich nicht | Führen Sie die oben genannten Prüfungen durch |

Nennen Sie Ihrem Administrator den Zeitpunkt des Fehlers: Er sieht den Grund in Ihrem
Anmeldeverlauf.
