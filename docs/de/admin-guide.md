# Administratorhandbuch

[English](../admin-guide.md) · [Français](../fr/admin-guide.md) · [Español](../es/admin-guide.md) · [Italiano](../it/admin-guide.md) · **Deutsch**

Dieses Handbuch ist für den NS8-Administrator, der das VPN betreibt. Die VPN-Benutzer haben ihr
eigenes [Benutzerhandbuch](user-guide.md). Für die Entwickler des Moduls gibt es
[So funktioniert das Netzwerk](network.md).

Die Beispiele verwenden den Hub `roadwarrior1` und einen zweiten Knoten mit `roadwarrior2`.

## Installation

Das Modul benötigt NethServer 8 Core 3.26.0 oder neuer, unter Rocky Linux 9 oder Debian 13.
Ältere Core-Versionen können das tun-Gerät unter Debian 13 nicht an einen rootless Container
übergeben (NethServer/ns8-core#1422).

```sh
add-module ghcr.io/stephdl/roadwarrior:latest 1
```

Die Ausgabe liefert den Namen der Instanz, zum Beispiel `roadwarrior1`. Das Modul lädt ein
zweites Image, `ghcr.io/stephdl/roadwarrior-server`, das OpenVPN und dnsmasq ausführt. Auf einem
Knoten kann nur eine Instanz laufen.

## Ein Hub und seine Knoten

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

Jede Instanz ist ein Hub, das ist der Standard, oder ein Knoten eines Hubs. Ein Hub ist ein
eigenes VPN mit eigenem Port, Netzwerk, eigenen Konten und eigenem Anmeldemodus. Allein stellt
er die Apps seines eigenen Knotens bereit. Ein Knoten eines Hubs fügt seinen Knoten diesem VPN
hinzu: Er hat keine Benutzer und öffnet keinen öffentlichen Port.

Ein Cluster kann ein VPN für alle Knoten betreiben, oder getrennte VPNs: andere Benutzer, eine
andere Benutzerdomäne oder ein anderer Anmeldemodus.

Auf Test-VMs erreichte ein Client etwa 300 Mbit/s zu einem anderen Knoten, über HTTP, HTTPS und SMB.
Rechnen Sie bei den Apps des Hub-Knotens mit demselben Wert: Deren Verkehr nimmt denselben Weg.

So bauen Sie ein VPN für mehrere Knoten:

1. Installieren Sie auf jedem Knoten mit Apps, die Sie erreichen möchten, eine Instanz.
2. Konfigurieren Sie eine Instanz als Hub: Host, Port, Netzwerk und Anmeldemodus. Tun Sie dies
   zuerst: Ein Knoten kann nur einem Hub beitreten, der existiert.
3. Öffnen Sie auf jedem anderen Knoten die Einstellungen, wählen Sie **Knoten eines Hubs** und
   wählen Sie den Hub aus. Der Knoten tritt ihm mit einem Speichern bei.

Die Seite **Knoten** des Hubs listet seine Knoten auf, was jeder freigibt und den Zustand ihrer
Verbindung. Auf einem Knoten eines Hubs zeigen die Seiten Konten, Sitzungen und Knoten eine
Schaltfläche, die dieselbe Seite auf dem Hub öffnet. Über die Befehlszeile:

```sh
api-cli run module/roadwarrior1/list-spokes
api-cli run module/roadwarrior1/remove-spoke --data '{"module_id": "roadwarrior2"}'
```

Um einen Knoten über die Befehlszeile beitreten zu lassen, übertragen Sie die Anfrage des
Knotens zum Hub und dann die Antwort zurück:

```sh
csr=$(api-cli run module/roadwarrior2/request-spoke-certificate | jq .csr)
join=$(api-cli run module/roadwarrior1/add-spoke --data "{\"module_id\": \"roadwarrior2\", \"csr\": $csr}")
api-cli run module/roadwarrior2/configure-module --data "{\"mode\": \"spoke\", \"hub\": \"roadwarrior1\", \"expose_samba\": true, \"join\": $join}"
```

`add-spoke` signiert nur eine Anfrage, die von dieser Instanz erstellt wurde. Eine Anfrage, die
auf eine andere lautet, schlägt mit `csr_mismatch` fehl.

## Einstellungen

Füllen Sie die Seite Einstellungen aus, oder führen Sie `configure-module` auf dem Hub aus:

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

`host`, `port`, `network` und `auth_mode` sind auf einem Hub erforderlich. Ein Knoten eines
Hubs sendet nur `mode`, `hub`, `expose_samba` und `expose_ssh`.

### Felder

Diese Felder gelten für einen Hub und für einen Knoten eines Hubs:

- `mode`: `hub` (Standard) oder `spoke`, ein Knoten eines Hubs.
- `hub`: bei `spoke` die Instanz des Hubs, dem dieser Knoten beitritt, zum Beispiel
  `roadwarrior1`.
- `expose_samba`: die Ports des Samba-Domänencontrollers des Knotens öffnen und eine Route zu
  ihm an die Clients übertragen. Siehe
  [Ein Domänencontroller auf dem Hub-Knoten](#ein-domänencontroller-auf-dem-hub-knoten).
- `expose_ssh`: SSH von den VPN-Benutzern annehmen, auf den Ports, auf denen sshd antwortet.

Diese Felder sind nur für einen Hub:

- `host`: Name oder Adresse, mit der sich die Clients verbinden. Beim ersten Mal schlägt die
  Seite Einstellungen den FQDN des Knotens vor. Verwenden Sie besser einen eigenen Namen, zum
  Beispiel `vpn.example.org`: siehe [DNS](#dns).
- `port`: UDP-Port, von 1024 bis 65535. Er muss auf dem Knoten frei sein. Leiten Sie ihn auf
  Ihrem Router an den Knoten weiter.
- `network`: privates IPv4-Netzwerk von /16 bis /28, zum Beispiel `10.8.0.0/24`. Der Hub belegt
  zusätzlich das benachbarte Netzwerk für die Verbindung der Knoten, hier `10.8.1.0/24`. Dieses
  Paar darf sich weder mit dem Netzwerk des Clusters noch mit einem Netzwerk des Knotens
  überschneiden, und beide Hälften müssen privat sein. Wählen Sie ein Netzwerk, das größer als
  die Anzahl der Konten ist, damit jedes Konto seine VPN-Adresse behält.
- `auth_mode`: `certificate`, oder `certificate_password`, um zusätzlich das Passwort der
  Benutzerdomäne zu prüfen.
- `user_domain`: die Benutzerdomäne, erforderlich bei `certificate_password`.
- `totp_required`: Konten ohne Authenticator abweisen. Erfordert `certificate_password`.
- `full_tunnel`, **Den gesamten Verkehr über den Hub senden**: den gesamten Verkehr der Benutzer
  über den Hub ins Internet senden. Siehe
  [Der gesamte Verkehr über den Hub](#der-gesamte-verkehr-über-den-hub).
- `require_post_quantum`, **Post-Quantum-Schlüsselaustausch verlangen**: nur die VPN-Apps
  annehmen, die ihn anbieten. Standardmäßig aus. Siehe
  [Den Post-Quantum-Schlüsselaustausch verlangen](#den-post-quantum-schlüsselaustausch-verlangen).
- `lan_access`, **Das lokale Netzwerk des Hubs für das VPN öffnen**: die Netzwerke aus
  `lan_networks` für die Benutzer öffnen. Siehe
  [Netzwerke hinter dem Hub](#netzwerke-hinter-dem-hub).
- `lan_networks`, **Zu öffnende Netzwerke oder Adressen**: die privaten Netzwerke hinter dem
  Hub-Knoten, zum Beispiel `["192.168.1.0/24"]`. Eine einzelne Adresse wird als /32
  gespeichert. Standardmäßig leer.

Wenn eine Anfrage ein Feld auslässt, behalten `full_tunnel`, `require_post_quantum`,
`lan_access` und `lan_networks` ihren gespeicherten Wert. `totp_required`, `expose_samba` und
`expose_ssh` werden auf false gesetzt.

Was die VPN-Benutzer erreichen:

```mermaid
flowchart LR
    U["VPN user"] --> H["hub"]
    H --> N["nodes of the hub<br/>web apps"]
    H -. "with expose_samba" .-> S["Samba domain controllers"]
    H -. "with expose_ssh" .-> SSH["SSH of the nodes"]
    H -. "with lan_access" .-> L["LAN behind the hub node"]
    H -. "with full_tunnel" .-> I["Internet"]
```

Die auf einem Knoten offenen Ports:

| Port | Offen |
| --- | --- |
| 80/tcp, 443/tcp | immer, Traefik |
| 53/tcp, 53/udp | immer, der Resolver |
| Samba-Ports, NTP 123/udp | mit `expose_samba` |
| SSH | mit `expose_ssh`, sonst abgelehnt |

Der SSH-Port ist derjenige unter den von der Firewall des Knotens geöffneten Ports, auf dem
sshd antwortet. Das Modul prüft ihn bei jedem Speichern: Nachdem Sie sshd verschoben haben,
speichern Sie die Einstellungen erneut.

### Den Post-Quantum-Schlüsselaustausch verlangen

Standardmäßig verbinden sich die Benutzer mit dem besten Schlüsselaustausch, den ihre App
kennt. Eine aktuelle App verwendet `X25519MLKEM768`, den ein künftiger Quantencomputer nicht
brechen kann. Eine ältere App verwendet `X25519`, und ihr Verkehr könnte, wenn er heute
aufgezeichnet wird, später gelesen werden.

Ist **Post-Quantum-Schlüsselaustausch verlangen** eingeschaltet, im Abschnitt
**Verbindungssicherheit** der Seite Einstellungen, weist der Benutzerserver eine App ab, die
`X25519MLKEM768` nicht anbietet oder auf TLS 1.2 beschränkt ist. Das ist bei den Apps der Fall,
die mit einer OpenSSL-Version vor 3.5 gebaut wurden, wie die von Debian 12 oder Ubuntu 24.04.
Die abgewiesene App zeigt höchstens `TLS handshake failed` an, informieren Sie also die
Benutzer, bevor Sie die Option einschalten.

Listen Sie vor der Änderung die Verbindungen auf, die unterbrochen würden. Führen Sie diesen
Befehl auf dem Hub-Knoten aus:

```sh
journalctl -t ovpn-server -g "key agreement" | grep -v "key agreement: X25519MLKEM768"
```

Suchen Sie nach der Änderung die abgewiesenen Clients. Sie schließen den Handshake nie ab, der
erste Befehl zeigt sie also nicht:

```sh
journalctl -t ovpn-server -g "no suitable key share|no shared cipher"
```

`no suitable key share` ist eine auf X25519 beschränkte App, `no shared cipher` eine auf TLS 1.2
beschränkte App.

Eine Änderung des Schalters startet den Hub neu: Jede Sitzung und die Verbindung der Knoten
werden einmal unterbrochen und kommen dann zurück, außer den älteren Apps. Die Benutzer
behalten ihr Profil. Wird er ausgeschaltet, kann sich wieder jede App verbinden. Die Verbindung
der Knoten verlangt immer den Post-Quantum-Austausch, mit oder ohne diesen Schalter.

### Ein Domänencontroller auf dem Hub-Knoten

Ein Domänencontroller kann auf demselben Knoten wie der Hub laufen, sogar auf der Hauptadresse
des Knotens. Ist `expose_samba` eingeschaltet, erreichen ihn die Benutzer über das VPN, und er
sieht ihre VPN-Adresse. Speichern Sie die Einstellungen des Hubs erneut, nachdem Sie einen
Domänencontroller hinzugefügt oder seine Adresse geändert haben.

Was seine Adresse öffnet, hängt davon ab, wo sie liegt:

- Auf der Hauptnetzwerkkarte des Knotens, Hauptadresse oder eine zweite: nur die Samba-Ports
  und Ping. SSH, cluster-admin auf 80 und 443, 9090 und 9100 bleiben geschlossen, auch wenn
  `expose_ssh` eingeschaltet ist.
- Auf einer anderen Karte oder auf einem anderen Knoten: die Ports der obigen Tabelle. 80 und
  443 sind offen, cluster-admin eingeschlossen, und SSH, wenn `expose_ssh` eingeschaltet ist.
  9090 und 9100 bleiben geschlossen.

Das VPN übernimmt den Verkehr zur Adresse eines freigegebenen Domänencontrollers, oft die
LAN-Adresse seines Knotens. SSH zu dieser Adresse schlägt dann fehl, außer im zweiten Fall mit
eingeschaltetem `expose_ssh`. SSH zur öffentlichen Adresse des Knotens funktioniert weiterhin.

Ein Benutzer im Büro, in einem privaten Netzwerk, erhält keine Route zum Domänencontroller, wenn
dessen Adresse zugleich die Adresse des Servers ist. Der Computer erreicht ihn direkt über das LAN,
und der Realm wird weiterhin über das VPN aufgelöst.

Wenn der Router des Büros die Quelle der Verbindungen verbirgt, die er aus dem Internet an den
Hub weiterleitet, sieht jeder Benutzer wie ein Benutzer im Büro aus. Die Benutzer außerhalb
erreichen dann diesen Domänencontroller nicht.

### Der gesamte Verkehr über den Hub

Ist `full_tunnel` eingeschaltet, erreichen die Benutzer das Internet über den Hub, mit der
öffentlichen Adresse des Hub-Knotens. Beachten Sie:

- Zum Internet hin wird kein Port gefiltert. Spam oder ein Angriff von einem infizierten Laptop
  geht mit der Adresse Ihres Knotens hinaus.
- Das LAN hinter dem Hub-Knoten bleibt geschlossen, außer Sie
  [öffnen es](#netzwerke-hinter-dem-hub).
- Die Clients weisen IPv6 ab: Eine reine IPv6-Website öffnet sich nicht, eine Website mit
  beiden öffnet sich über IPv4.
- Die DNS-Anfragen gehen an den Resolver des Hubs. Windows-Clients erhalten außerdem
  `block-outside-dns`. Der Befehl `openvpn` unter Linux benötigt eine zusätzliche Option, die
  im [Benutzerhandbuch](user-guide.md#linux-mit-dem-befehl-openvpn) steht.

Eine Änderung dieser Einstellung schließt jede VPN-Sitzung einmal, nehmen Sie sie also vor,
wenn niemand verbunden ist. Bitten Sie die Benutzer, jedes Mal Folgendes zu tun, wenn Sie die
Einstellung ein- oder ausschalten:

- Alle: ein neues Profil herunterladen. Bei eingeschalteter Einstellung kommt der Client dann
  nach einem langen Ausfall von selbst zurück. Bei ausgeschalteter Einstellung folgt der Client
  dem Hub, wenn sich dessen Adresse ändert.
- Mit NetworkManager: `never-default` ändern, dann das VPN aus- und wieder einschalten. Bis
  dahin zeigt sich das VPN als verbunden, aber der Verkehr verlässt das Gerät außerhalb des
  VPN, oder das Internet geht verloren. Das
  [Benutzerhandbuch](user-guide.md#linux-mit-networkmanager) nennt die Befehle.
- Mit dem Befehl `openvpn`: Wenn die Einstellung eingeschaltet ist, die DNS-Option aus dem
  Benutzerhandbuch hinzufügen. Der Befehl verbindet sich von selbst wieder. Auf einem
  Linux-System mit ausgeschaltetem IPv6 bricht er mit `Linux can't add IPv6 to interface tun0`
  ab, bis der Benutzer die Option aus dem
  [Benutzerhandbuch](user-guide.md#linux-mit-dem-befehl-openvpn) hinzufügt.

`get-configuration` gibt `exit_state` zurück, gelesen aus den geladenen Regeln:

| `exit_state` | Bedeutung |
| --- | --- |
| `off` | `full_tunnel` ist ausgeschaltet, oder die Instanz ist ein Knoten eines Hubs |
| `open` | die Benutzer erreichen das Internet über den Hub |
| `closed` | der Hub konnte seine Regeln nicht laden. Die Benutzer erreichen die Knoten, aber nicht das Internet |
| `unknown` | der Server ist gestoppt, oder seine Regeln sind noch nicht geladen |

Bei `closed` zeigt die Seite Einstellungen einen Fehler an. Lesen Sie die Protokolle des
Moduls, speichern Sie dann die Einstellungen erneut oder schalten Sie die Option aus.

### Netzwerke hinter dem Hub

Schalten Sie `lan_access` ein und tragen Sie in `lan_networks` die Netzwerke ein, die die
Benutzer erreichen dürfen, zum Beispiel das eines Druckers oder eines NAS. Das funktioniert mit
ein- oder ausgeschaltetem `full_tunnel` und auf einer zweiten Netzwerkkarte des Knotens. Der
Internetausgang benötigt es nicht.

Bevor Sie die Liste füllen, aktualisieren Sie die Instanz jedes Knotens dieses Hubs. Jeder
Knoten veröffentlicht die Adressen seiner Maschine, damit der Hub sie abweisen kann. Solange
ein Knoten sie nicht veröffentlicht hat, bleibt das LAN für alle geschlossen. Der
Internetausgang und die Knoten bleiben offen.

Wählen Sie die Netzwerke:

- Führen Sie die kleinsten Netzwerke auf, die Sie benötigen, bis hin zu einer einzelnen
  Adresse. Der Router eines aufgeführten Netzwerks ist ebenfalls erreichbar, samt seiner
  Administrationsseite.
- Ein Benutzer, dessen Heimnetz dieselben Adressen wie ein aufgeführtes Netzwerk verwendet,
  erreicht nur eines von beiden. Wählen Sie besser ein Büronetzwerk, das zu Hause selten
  verwendet wird, nicht `192.168.0.0/24` oder `192.168.1.0/24`.
- Unter der Liste zeigt die Seite Einstellungen für jedes private Netzwerk der Karten des
  Hub-Knotens, das noch nicht aufgeführt ist, eine Schaltfläche an. Ein Klick fügt es hinzu,
  und nichts wird gespeichert, bis Sie speichern. Ein Knoten in einem Container hat keine
  eigene Karte und erhält daher keine Schaltfläche: Geben Sie das Netzwerk ein.
- Auf einem gemieteten Server kann das Netzwerk einer Schaltfläche dem Anbieter und anderen
  Kunden gehören. Fügen Sie es nur hinzu, wenn Ihre eigenen Geräte darin sind.

Was die Benutzer erreichen:

- Die Geräte sehen die Adresse des Hub-Knotens, nicht die VPN-Adresse des Benutzers. Sie können
  die Benutzer nicht unterscheiden.
- Der Hub-Knoten und jeder Knoten dieses Hubs bleiben über das LAN geschlossen, auf jedem Port.
  Die Benutzer erreichen sie über das VPN. Eine Adresse, die einem Knoten später hinzugefügt
  wird, wird erst abgewiesen, nachdem die VPN-Unit dieses Knotens neu gestartet wurde oder
  nachdem der Knoten oder der Hub gespeichert wurde.
- Ein Cluster-Knoten, der kein Knoten dieses Hubs ist, wird wie jeder Computer des LAN
  erreicht, SSH eingeschlossen. Machen Sie ihn zu einem Knoten dieses Hubs, oder lassen Sie
  sein Netzwerk aus der Liste heraus.
- Ein Benutzer im Büro, in einem aufgeführten Netzwerk, erhält keine Route dorthin: Der
  Computer erreicht es direkt. Dasselbe gilt für einen Benutzer in einem anderen privaten
  Netzwerk des Büros, wenn die Serveradresse in einem aufgeführten Netzwerk liegt. Die
  Protokolle des Moduls nennen das Konto und die ausgelassene Route. Wenn der Router des Büros
  die Quelle der Verbindungen verbirgt, die er aus dem Internet an den Hub weiterleitet, sieht
  jeder Benutzer wie ein Benutzer im Büro aus und erhält keine Route zu diesem Netzwerk.
- Ein LAN-Name funktioniert nur, wenn der Hub-Knoten ihn auflöst. Ist `full_tunnel`
  ausgeschaltet, senden die Benutzer nur die Domänen der Apps an den Hub: Ein LAN-Name unter
  der übergeordneten Domäne des Knotens funktioniert, ein Name wie `printer.lan` nicht.
  Verwenden Sie die IP-Adresse. Ist `full_tunnel` eingeschaltet, funktioniert jeder Name, den
  der Knoten auflöst.

Wenn Sie die Liste ändern, bleiben die Benutzer verbunden:

- Ein entferntes Netzwerk wird sofort geschlossen, offene Verbindungen eingeschlossen, auch für
  ein Gerät, das weiter sendet, etwa eine Kamera.
- Ein neues Netzwerk kommt bei der nächsten Verbindung jedes Benutzers.
- Bitten Sie die NetworkManager-Benutzer, das VPN aus- und wieder einzuschalten. Sonst
  verlieren sie bei der nächsten automatischen erneuten Verbindung ihre VPN-Routen, und ihr
  Verkehr verlässt das Gerät außerhalb des VPN. Der Befehl `openvpn` benötigt nichts.

Wenn Sie den Zugang ausschalten, hat der Hub keine Route und keine Regel für das LAN und behält
die Liste für das nächste Mal. Über die Befehlszeile:

- `lan_access: true` benötigt eine Liste, gesendet oder gespeichert, sonst schlägt es mit
  `lan_networks_required` fehl.
- Eine Liste, die ohne `lan_access` gesendet wird, wird nur gespeichert, wenn der Zugang mit
  `lan_access: false` ausgeschaltet wurde. In allen anderen Fällen öffnet sie das LAN sofort, auch
  bei einem Hub, der nie eine Liste hatte. Senden Sie `lan_access: false` mit der Liste, damit es
  geschlossen bleibt.
- `lan_networks: []` ohne `lan_access` schließt das LAN, schaltet den Zugang aber nicht aus: Die
  nächste Liste öffnet es wieder.

Das Update, das `lan_access` eingeführt hat, schaltet es bei einem Hub ein, der bereits eine
Liste hatte. Bevor Sie zu einer Version ohne diese Einstellung zurückkehren, leeren Sie die
Liste: Diese Version öffnet eine behaltene Liste.

#### Zustand des LAN

`get-configuration` gibt zurück:

- `lan_access`: true, wenn der Zugang eingeschaltet und die Liste nicht leer ist.
- `lan_networks`: die gespeicherte Liste, auch bei ausgeschaltetem Zugang. Sie sagt nicht, dass
  das LAN offen ist.
- `node_networks`: die Netzwerke der Schaltflächen.
- `lan_state`: aus den geladenen Regeln gelesen, siehe unten.
- `lan_blocked_by`: die Knoten, die ihre Adressen nicht veröffentlicht haben. Leer, wenn der
  Zugang ausgeschaltet oder die Liste leer ist.

| `lan_state` | Bedeutung | Was tun |
| --- | --- | --- |
| `off` | der Zugang ist ausgeschaltet oder die Liste ist leer, und keine Regel nimmt ein Netzwerk an, oder die Instanz ist ein Knoten eines Hubs | nichts |
| `open` | die Regeln nehmen die aufgeführten Netzwerke an | nichts. Bei ausgeschaltetem Zugang oder leerer Liste hat ein fehlgeschlagenes Speichern die alten Regeln geladen gelassen: erneut speichern |
| `closed` | der Hub konnte seine Regeln nicht laden, oder `lan_blocked_by` nennt einen Knoten. Die Benutzer erreichen die Knoten, aber nicht das LAN | die Protokolle des Moduls lesen. Die Instanz jedes genannten Knotens aktualisieren, oder ihn aus dem Hub entfernen, wenn er ihn verlassen hat. Dann die Einstellungen des Hubs erneut speichern |
| `unknown` | der Server ist gestoppt, oder seine Regeln sind noch nicht geladen | den Server starten oder warten |

Ein Speichern schlägt fehl, wenn der Hub seine Regeln nicht neu laden kann. Die alten Regeln können
dann noch geladen sein, so dass ein entferntes Netzwerk noch offen sein kann. Das Protokoll sagt,
was geladen ist, wenn der Hub es lesen kann, und ebenso `lan_state` und `exit_state`: `exit_state`
ist bei ausgeschaltetem `full_tunnel` `open`, wenn die alten Regeln noch geladen sind. Lesen Sie die
Protokolle des Moduls und speichern Sie dann erneut.

Ein Knoten sendet seine Adressen an den Leader-Knoten. Ist der Leader ausgeschaltet, behält der
Hub die alten Adressen eines Knotens, so dass eine neue über das LAN antwortet. Wenn ein Knoten
während eines Ausfalls des Leaders seine Adresse geändert hat, speichern Sie danach die
Einstellungen des Hubs.

### Gesperrte Einstellungen

Solange Konten vorhanden sind, können `host`, `port`, `network` und `auth_mode` nicht geändert
werden. Host, Port und Anmeldeabfrage stehen in jedem bereits versendeten Profil, und das
Netzwerk steht in den Zulassungslisten der HTTP-Routen. Entfernen Sie alle Konten, um sie zu
ändern.

### Validierungsfehler

| Fehler | Bedeutung |
| --- | --- |
| `invalid_network` | keine Netzwerkadresse |
| `network_not_allowed` | kein privates IPv4, oder außerhalb von /16 bis /28 |
| `network_overlap` | das Netzwerk oder seine Verbindungshälfte überschneidet sich mit dem Netzwerk des Clusters oder einem Netzwerk eines Knotens |
| `link_not_private` | die Verbindungshälfte ist öffentlich, wie bei `192.168.0.0/16` |
| `port_in_use` | ein anderer Dienst verwendet den UDP-Port |
| `host_locked`, `port_locked`, `network_locked`, `auth_mode_locked` | es sind Konten vorhanden |
| `user_domain_required`, `user_domain_not_found` | Passwortmodus ohne gültige Domäne |
| `totp_needs_password` | `totp_required` im Zertifikatsmodus |
| `hub_not_found` | der Hub existiert nicht |
| `not_joined` | senden Sie die Antwort von `add-spoke` als `join` |
| `link_overlap` | das Verbindungsnetz des Hubs überschneidet sich mit einem Netzwerk dieses Knotens |
| `accounts_exist` | ein Knoten eines Hubs hat keine Benutzer: entfernen Sie diese zuerst |
| `hub_has_spokes` | entfernen Sie die anderen Knoten, bevor Sie die Hub-Rolle aufgeben oder das Netzwerk ändern |
| `lan_networks_required` | `lan_access` ist true bei leerer Liste, oder ohne gesendete und ohne gespeicherte Liste |
| `invalid_lan_network` | ein Eintrag in `lan_networks` ist kein IPv4-Netzwerk und keine Adresse, oder er hat Host-Bits, wie `192.168.1.5/24` |
| `lan_network_not_private` | ein Eintrag in `lan_networks` liegt außerhalb von `10.0.0.0/8`, `172.16.0.0/12` und `192.168.0.0/16` |
| `lan_network_overlap` | ein Eintrag in `lan_networks` überschneidet sich mit dem VPN-Netzwerk, seiner Verbindungshälfte oder dem Netzwerk des Clusters |
| `too_many_lan_networks` | mehr als 20 Einträge in `lan_networks` |

Die Fehler zu `lan_networks` liefern den fehlerhaften Eintrag als Wert. Die Überschneidung wird
nur geprüft, wenn der Zugang am Ende eingeschaltet ist: Eine behaltene Liste darf sich mit
einem neuen VPN- oder Cluster-Netzwerk überschneiden, solange der Zugang ausgeschaltet ist, und
beim Einschalten wird sie erneut geprüft. Eine Wiederherstellung prüft die gespeicherte Liste
ebenfalls gegen den Cluster, wenn der Zugang eingeschaltet ist: Bei einer Überschneidung bleibt
der Hub gestoppt, bis Sie die Liste korrigieren.

Beim Speichern bleiben die Benutzer verbunden, wenn sich nur der Resolver oder die Routen
ändern, zum Beispiel `expose_samba`. Eine Änderung der Servereinstellungen startet ihn neu und
trennt die Sitzungen.

## Eine App den VPN-Benutzern vorbehalten

Um eine Web-App für das Internet zu schließen und sie den VPN-Benutzern vorzubehalten, fügen
Sie das VPN-Netzwerk, zum Beispiel `10.8.0.0/24`, in **Anfragen erlauben von** der HTTP-Route
der App ein. Traefik antwortet dann allen anderen mit 403. Das funktioniert auf jedem Knoten
des Hubs: Der Knoten sieht die VPN-Adresse des Benutzers.

## Konten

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

Namen entsprechen `^[A-Za-z0-9][A-Za-z0-9._-]{0,63}$`, und `server` ist reserviert. Verwenden
Sie im Passwortmodus den Benutzernamen der Benutzerdomäne: Die Anmeldung muss zum Namen im
Zertifikat passen.

`list-accounts` gibt für jedes Konto den Zertifikatsstatus, den Authenticator-Status, den
Sitzungszustand, die Deaktivierungsmarkierung sowie den Zeitpunkt der Erstellung und der
letzten Anmeldung zurück. Außerdem gibt es `expires_at` zurück, leer ohne Enddatum, `expired`,
true, sobald der Hub-Knoten es überschritten hat, und die gespeicherten Rechte `allow_internet`
und `allow_lan`.

- `remove-account` widerruft das Zertifikat und schließt die Sitzung.
- `disable-account` schließt die Sitzung und weist jede neue ab, in jedem Anmeldemodus. Das
  Zertifikat bleibt gültig, so dass `enable-account` den Zugriff mit demselben Profil
  wiederherstellt. Ein deaktiviertes Konto kann keinen Authenticator erhalten, bestätigen oder
  zurücksetzen und sein Zertifikat nicht erneuern.
- `renew-account` widerruft das Zertifikat, stellt ein neues aus und schließt die Sitzung. Der
  Authenticator und der Anmeldeverlauf bleiben erhalten. Das alte Profil funktioniert nicht
  mehr, senden Sie also das neue. Verwenden Sie dies, wenn ein Laptop verloren gegangen ist,
  das Konto aber bleiben muss.
- `kill-session` schließt die offene Sitzung und weist den Client an, sich zu beenden, statt
  sich neu zu verbinden. Das Sitzungstoken funktioniert ebenfalls nicht mehr, so dass der
  Benutzer Passwort und Code erneut eingibt. Es gibt `no_session` zurück, wenn das Konto nicht
  verbunden ist.

Diese vier Aktionen schlagen fehl, wenn die offene Sitzung nicht geschlossen werden kann: Sie
kann noch offen sein. `disable-account` und `renew-account` haben ihre Änderung gespeichert:
Führen Sie `kill-session` aus, um es erneut zu versuchen. `remove-account` hat das Zertifikat
widerrufen, behält aber das Konto: Führen Sie es erneut aus.

Zertifikate und die Sperrliste sind 10 Jahre gültig, die CA 20 Jahre. Die Seite Status warnt 90
Tage, bevor die CA abläuft.

### Enddatum

Ab seinem Enddatum wird ein Konto in jedem Anmeldemodus abgewiesen, wie ein deaktiviertes
Konto. Ohne Datum gibt es keine Begrenzung.

```sh
api-cli run module/roadwarrior1/add-account --data '{"name": "john", "expires_at": "2027-01-01T00:00:00Z"}'
api-cli run module/roadwarrior1/set-account-expiry --data '{"name": "john", "expires_at": "2027-07-01T00:00:00Z"}'
api-cli run module/roadwarrior1/set-account-expiry --data '{"name": "john", "expires_at": ""}'
```

- `expires_at` ist die erste Sekunde der Abweisung, in UTC, nach der Uhr des Hub-Knotens.
- Die Seite Konten fragt nach dem letzten Zugriffstag, in der Zeitzone des Browsers. Sie sendet
  die Mitternacht, die diesen Tag beendet.
- `set-account-expiry` benötigt beide Felder. Ein leeres `expires_at` entfernt das Datum. Ein
  fehlendes ist ein Fehler und ändert nichts.
- Ein anderes Datumsformat wird mit `invalid_expires_at` abgewiesen, ein Datum, das jetzt oder
  in der Vergangenheit liegt, mit `expires_at_past`. Das Senden des bereits gespeicherten
  Datums bewirkt nichts, auch bei einem vergangenen, außer nach einer Sitzung, die nicht
  geschlossen werden konnte, siehe unten.
- Ein abgelaufenes Konto behält sein Zertifikat und sein Profil: Ein späteres Datum, oder kein
  Datum, lässt dasselbe Profil wieder eine Verbindung herstellen. Solange es abgelaufen ist, können
  Sie es weiterhin aktivieren oder erneuern, seinen Authenticator einrichten oder sein Profil
  herunterladen.
- `enable-account` ändert das Datum nicht. Ein deaktiviertes und abgelaufenes Konto wird als
  deaktiviert abgewiesen.

Was mit einer offenen Sitzung geschieht:

- Zum Enddatum schließt der Server die Sitzung. Der Client sieht noch etwa eine Minute
  verbunden aus, aber nichts wird übertragen. Dann versucht er es erneut und wird abgewiesen.
- Ein früheres Datum, oder ein erstmals gesetztes Datum, schließt die Sitzung sofort. Der
  Benutzer verbindet sich von Hand neu, im Passwortmodus mit dem Passwort, und erhält die neue
  Grenze.
- Ein späteres Datum, oder kein Datum, behält die Sitzung. Sie wird dennoch zum alten Datum
  geschlossen, dann kommt der Client innerhalb von etwa einer Minute von selbst zurück.
- Wenn die Sitzung nicht geschlossen werden kann, schlägt `set-account-expiry` fehl und das
  Protokoll meldet es. Das Datum ist gespeichert, aber die Sitzung kann offen bleiben. Senden
  Sie dasselbe Datum erneut, um es noch einmal zu versuchen.

Ein von Hand in `accounts.json` geändertes Enddatum, das das Modul nicht lesen kann, weist das Konto
ab, mit `account_expired` im Anmeldeverlauf. `list-accounts` zeigt es als abgelaufen an. Setzen Sie
mit `set-account-expiry` ein neues Datum.

### Internet und lokales Netzwerk pro Konto

`allow_internet` erlaubt einem Konto, über den Hub ins Internet zu gehen. `allow_lan` erlaubt
ihm, die Netzwerke hinter dem Hub zu erreichen. Beide sind standardmäßig eingeschaltet.

```sh
api-cli run module/roadwarrior1/add-account --data '{"name": "john", "allow_internet": false}'
api-cli run module/roadwarrior1/set-account-rights --data '{"name": "john", "allow_internet": true, "allow_lan": false}'
```

- `add-account` nimmt beide Felder optional an. Ein fehlendes Feld erteilt das Recht.
- `set-account-rights` benötigt die drei Felder. Ein fehlendes Feld ist ein Fehler und ändert
  nichts. Ein unbekanntes Konto schlägt mit `account_not_found` fehl.
- Die Einstellungen des Hubs bleiben die Hauptschalter. Ein Recht gewährt nichts, solange
  `full_tunnel` oder `lan_access` ausgeschaltet ist, es bleibt aber erhalten für den Fall, dass
  die Einstellung wieder eingeschaltet ist. `list-accounts` gibt in beiden Fällen die
  gespeicherten Rechte zurück.

Was eine Änderung bei einer offenen Sitzung bewirkt:

- Ein entzogenes Recht schließt den Zugang und die Sitzung dieses Kontos sofort, auch wenn die
  Einstellung des Hubs ausgeschaltet ist. Die anderen Benutzer bleiben verbunden. Der Benutzer
  verbindet sich von Hand neu, im Passwortmodus mit dem Passwort.
- Ein erteiltes Recht behält die Sitzung. Es wirkt bei der nächsten Verbindung: Der Benutzer
  schaltet das VPN aus und wieder ein.
- Wenn die Sitzung nicht geschlossen werden kann, schlägt `set-account-rights` fehl und das
  Protokoll meldet es. Die Rechte sind gespeichert. Senden Sie dieselben Werte erneut: Die
  Sitzung wird geschlossen, wenn dem Konto das Recht noch fehlt. Ohne einen solchen Fehlschlag
  schließen dieselben Werte niemanden und schreiben nur die Rechte für den Server erneut.
- Es funktioniert auch bei gestopptem oder noch startendem Server.

Was die Rechte nicht abdecken:

- Jedes Konto erreicht weiterhin die Web-Apps der Knoten, einen freigegebenen Samba-DC auf
  dessen Ports und SSH eines Knotens, der es öffnet.
- Der Resolver des Hubs beantwortet weiterhin jeden Namen, auch für ein Konto ohne das
  Internetrecht. Ein DNS-Tunnel bleibt möglich.
- Ein Konto ohne das Internetrecht behält seine eigene Internetverbindung. Ein seinem Profil
  hinzugefügtes `redirect-gateway` bringt nichts über den Hub nach draußen.
- Mit NetworkManager hat dieser Benutzer überhaupt kein Internet, bis die VPN-Verbindung auf
  ihre eigenen Netzwerke beschränkt wird, wie bei einem Hub mit ausgeschaltetem `full_tunnel`.
  Es gelangt nichts nach außen. Das
  [Benutzerhandbuch](user-guide.md#linux-mit-networkmanager) nennt die Option.

Wenn bei einer Anmeldung oder in der Datei etwas nicht stimmt, erhält das Konto weniger
Zugriff:

- Wenn der Hub die Rechte bei einer Anmeldung nicht lesen oder anwenden kann, erreicht das
  Konto nur die Knoten, und das Protokoll des Servers sagt warum.
- Wenn der Hub nicht feststellen kann, ob die VPN-Adresse noch ein Recht ihres letzten Benutzers
  hält, weist er die Anmeldung mit `error` im Anmeldeverlauf ab.
- Ein anderer Wert als `true` oder `false`, von Hand in `accounts.json` geschrieben, erteilt
  kein Recht, und das Modul protokolliert ihn. `set-account-rights` schreibt wieder einen
  sauberen Wert.

Ein Downgrade auf eine Version ohne die Rechte gibt jedem Konto beide zurück.

### Profil

Auf der Seite Konten liefert **Profil herunterladen** die Datei `NAME@HOST.ovpn`.
**ZIP-Archiv herunterladen** liefert dasselbe Profil, die Schlüssel als separate Dateien
(`ca.crt`, `NAME.crt`, `NAME.key`, `tls-crypt.key`) und ein zweites Profil,
`NAME@HOST-separate-files.ovpn`, das auf sie verweist. Verwenden Sie das Archiv für einen
Client, der jede Datei einzeln verlangt, wie die Netzwerkeinstellungen von GNOME.

Das Profil enthält die CA, das Client-Zertifikat und den Schlüssel sowie den
tls-crypt-Schlüssel. Der Server überträgt die Routen und die DNS-Einstellungen bei jeder
Verbindung und fragt nach dem Authenticator-Code, wenn das Konto einen Authenticator hat. So
funktioniert das Profil auch dann weiter, wenn später ein Authenticator eingerichtet wird.

Im Zertifikatsmodus gewährt das Profil allein den Zugriff. Senden Sie es über einen sicheren
Kanal, zusammen mit dem [Benutzerhandbuch](user-guide.md).

Über die Befehlszeile:

```sh
api-cli run module/roadwarrior1/download-client-config --data '{"name": "john"}'
```

`download-client-config`, `enroll-totp` und `get-login-history` verschlüsseln ihre Ausgabe, wenn
sie einen `public_key` erhalten, so wie ihn die Oberfläche sendet. Ohne ihn ist die Ausgabe
Klartext. Der Core bewahrt sie einige Stunden in Redis auf und repliziert sie auf jeden Knoten,
mitsamt dem Client-Schlüssel, dem TOTP-Geheimnis oder dem Verlauf. Verwenden Sie diese Form nur
zur Fehlersuche, als root.

## Authenticator (TOTP)

Im Passwortmodus kann ein Konto zusätzlich nach einem 6-stelligen Code aus einer
Authenticator-App fragen.

1. Wählen Sie auf der Seite Konten **Authenticator einrichten** für das Konto, mit dem Benutzer
   neben sich oder in einem Telefongespräch.
2. Der Benutzer scannt den QR-Code mit einer App wie FreeOTP, Aegis oder Google Authenticator,
   oder gibt das Geheimnis von Hand ein.
3. Geben Sie den Code ein, den die App anzeigt. Der Authenticator ist aktiv, sobald der Code
   akzeptiert wurde.

Das Geheimnis wird nur einmal angezeigt. Eine neue Einrichtung ersetzt es, und das vorherige
Geheimnis bleibt aktiv, bis das neue bestätigt ist. **Authenticator entfernen** entfernt ihn:
Der Benutzer meldet sich dann nur mit dem Passwort an, oder kann sich gar nicht anmelden, wenn
`totp_required` eingeschaltet ist.

```sh
api-cli run module/roadwarrior1/enroll-totp --data '{"name": "john"}'
api-cli run module/roadwarrior1/confirm-totp --data '{"name": "john", "code": "123456"}'
api-cli run module/roadwarrior1/reset-totp --data '{"name": "john"}'
```

Die Codes verwenden SHA-1, 6 Ziffern und Schritte von 30 Sekunden, mit einem Schritt Toleranz
auf jeder Seite. Ein Code funktioniert nur einmal. Er wird nur verbraucht, wenn das Passwort
richtig ist.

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

Die Abfrage dauert 3 Minuten und funktioniert nur einmal: Ein falscher Code schickt den
Benutzer zurück zum Passwort. Das Sitzungstoken deckt Neuaushandlungen und kurze erneute
Verbindungen für 12 Stunden ab, so dass der Benutzer nicht erneut gefragt wird.

## Anmeldeverlauf

Die Seite Konten zeigt den Verlauf jedes Kontos mit einem Datumsfilter an und lädt ihn als JSON
herunter, pro Konto oder für alle Konten.

```sh
api-cli run module/roadwarrior1/get-login-history --data '{}'
api-cli run module/roadwarrior1/get-login-history --data '{"name": "john"}'
api-cli run module/roadwarrior1/get-login-history --data '{"name": "john", "from": 1767225600, "to": 1769904000}'
```

Der Befehl gibt die Anmeldungen, die Abmeldungen und die abgewiesenen Versuche zurück, die neuesten
zuerst. Eine Abmeldung enthält die Sitzungsdauer und das Datenvolumen. Eine Abweisung enthält einen
Grund: `wrong_password`, `wrong_code`, `challenge_expired`, `code_reused`, `account_disabled`,
`account_expired`, `totp_not_enrolled`, `certificate_mismatch` oder `error`.

Drei optionale Felder:

- `from` und `to`: der Zeitraum, in Sekunden seit 1970. Ein Ereignis zum Zeitpunkt `from` wird
  zurückgegeben, ein Ereignis zum Zeitpunkt `to` nicht.
- `public_key`: RSA-OAEP-Schlüssel im Format SPKI, base64. Die Ausgabe ist dann nur `sealed`,
  mit `encoding` auf `gzip` gesetzt: Der Verlauf wird mit gzip komprimiert und dann
  verschlüsselt. [Profil](#profil) erklärt, warum man ihn verwendet.

| Fehler | Bedeutung |
| --- | --- |
| `invalid_period` | `from` ist nicht kleiner als `to` |
| `invalid_public_key` | kein RSA-Schlüssel mit 2048 Bit oder mehr |
| `server_not_running` | ein Schlüssel wurde bei gestopptem Server gesendet. Ohne Schlüssel ist die Liste leer |
| `history_too_large` | das versiegelte Ergebnis liegt über 7,5 MB gzip: wählen Sie einen kürzeren Zeitraum |

Nichts wird stillschweigend abgeschnitten: Ein fehlgeschlagenes Lesen des Verlaufs lässt die
Aktion ebenfalls fehlschlagen.

Der Server bewahrt die Ereignisse eines Jahres auf. Auf einer stark genutzten Instanz bleiben,
wenn die Datei 32 MB überschreitet, nur die letzten 100000 Ereignisse.

Die Schaltfläche **Anmeldeverlauf herunterladen** der Seite Konten öffnet ein Fenster zur Wahl des
Zeitraums, standardmäßig die letzten 30 Tage, heute eingeschlossen. Beide Tage sind vollständig
eingeschlossen, in der Zeitzone des Browsers. Leeren Sie ein Datum, um den Zeitraum in dieser
Richtung offen zu lassen. Ist das Ergebnis zu groß, wählen Sie einen kürzeren Zeitraum. Der Download
ist für den Browser verschlüsselt, und die JSON-Datei ist Klartext.

### Adressen sperren, die Passwörter erraten

CrowdSec kann die abgewiesenen Anmeldungen des Hubs lesen. Installieren Sie auf dem Knoten des
Hubs das CrowdSec-Modul und aktivieren Sie die Collection `pserranoa/openvpn`. Sie sperrt eine
IPv4-Adresse nach einigen Abweisungen in kurzer Zeit.

Nur ein falsches Passwort, ein falscher Code und ein Zertifikat eines anderen Benutzers zählen.
Ein deaktiviertes oder abgelaufenes Konto zählt nicht. So sehen Sie diese Zeilen:

```sh
journalctl -t ovpn-server -g "TLS Auth Error: ovpn-auth"
```

Die Collection zählt auch die Pakete, die ohne den Schlüssel des Servers gesendet werden,
`tls-crypt unwrapping failed`. Deren Quelladresse kann gefälscht sein, fügen Sie daher Ihre festen Adressen der
Allowlist von CrowdSec hinzu. Die Benutzer hinter einer öffentlichen Adresse teilen sich dieselbe
Sperre.

## Sitzungen

Die Seite **Sitzungen** listet die offenen Sitzungen auf, aktualisiert sich alle 30 Sekunden
und kann eine davon trennen. `get-vpn-status` gibt zurück, ob der Server läuft, die offenen
Sitzungen und das Ablaufdatum der CA.

## DNS

Der Hub betreibt einen Resolver auf der ersten Adresse des VPN-Netzwerks, zum Beispiel
`10.8.0.1`. Er beantwortet die Hostnamen der HTTP-Routen jedes Knotens des Hubs mit der Adresse
dieses Knotens im VPN. Den Samba-Realm jedes freigegebenen Domänencontrollers leitet er an
diesen Controller weiter. Andere Namen gehen an den Resolver des Hub-Knotens.

Ist das VPN verbunden, öffnen sich daher alle Websites auf diesen Knoten durch den Tunnel, auch
öffentliche Websites und auch wenn `full_tunnel` ausgeschaltet ist. Nur der Host des VPN-Servers ist
ausgenommen. Traefik sieht die VPN-Adresse des Clients, nicht seine öffentliche Adresse. Ist das VPN
getrennt, liefern dieselben Namen wieder ihre übliche Adresse. Siehe [die
Funktionsweise](network.md#dns).

Ein Knoten des Clusters, der dem Hub nicht beigetreten ist, steht nicht in dieser Liste. Seine
Websites behalten ihre übliche Adresse, oft die öffentliche, und eine App, die dem VPN-Netzwerk
vorbehalten ist, antwortet dort mit 403. Um sie über das VPN zu erreichen, installieren Sie eine
Instanz auf diesem Knoten und wählen Sie **Knoten eines Hubs**.

Verwenden Sie einen eigenen Namen für den VPN-Server, zum Beispiel `vpn.example.org`. Ist
`full_tunnel` ausgeschaltet, wird dieser Name nie über das VPN aufgelöst, so dass sich ein
Client immer neu verbinden kann. Ist es der FQDN des Knotens, bleibt cluster-admin unter diesem
Namen außerhalb des Tunnels. Ist `full_tunnel` eingeschaltet, fragt der Client jeden Namen über
das VPN ab, und ein mit dieser Einstellung erstelltes Profil löst den Servernamen auf, bevor es
sich verbindet.

Split-DNS benötigt einen Client mit OpenVPN 2.6 oder neuer. Der Server läuft mit OpenVPN 2.7.
Ältere Clients verbinden sich weiterhin, verwenden den VPN-Resolver aber möglicherweise nicht.

## cluster-admin für das VPN vorbehalten

cluster-admin läuft auf dem Leader-Knoten. Über das VPN antwortet es auf der Verbindungsadresse
dieses Knotens, zum Beispiel `https://10.8.1.2/cluster-admin/` mit dem Netzwerk `10.8.0.0/24`.
Die Seite Einstellungen des Hubs zeigt diese URL an, solange die Verbindung des Leaders steht.
Sie warnt stattdessen, wenn der Leader kein Knoten des Hubs ist oder seine Verbindung
unterbrochen ist. Die Seite Knoten und `list-spokes` liefern die Adresse jedes Knotens: Der
Leader ist derjenige mit `"leader": true`.

Um cluster-admin den VPN-Benutzern vorzubehalten, fügen Sie das VPN-Netzwerk in **Anfragen
erlauben von** der HTTP-Route `cluster-admin` ein. Der Browser warnt unter dieser URL vor dem
Zertifikat: Es ist nicht für eine IP-Adresse ausgestellt.

Wenn das VPN ausgefallen ist, antwortet cluster-admin dann allen mit 403. Behalten Sie den
SSH-Zugang zum Leader. Um es wieder zu öffnen, lesen Sie die Route, leeren Sie ihre Liste der
erlaubten Adressen und schreiben Sie sie zurück:

```sh
api-cli run module/traefik1/get-route --data '{"instance": "cluster-admin"}' |
  jq '.ip_allowlist = []' |
  api-cli run module/traefik1/set-route --data -
```

Ersetzen Sie `traefik1`, zweimal, durch die Traefik-Instanz des Leaders.

## Windows-Computer in der Domäne

Ist `expose_samba` eingeschaltet, öffnet das VPN die Ports des Domänencontrollers, NTP
eingeschlossen, und der Realm wird über den Tunnel aufgelöst.

Ein Computer, der bereits der Domäne beigetreten ist, öffnet die Sitzung mit seinen
zwischengespeicherten Anmeldedaten, dann verbindet der Benutzer das VPN. Kerberos, die
Freigaben und die Gruppenrichtlinien funktionieren von dort aus, die Richtlinien bei ihrer
nächsten Aktualisierung.

Eine Netzwerkanmeldung vor der Sitzung, für einen neuen Benutzer oder ein abgelaufenes
Passwort, erfordert, dass das VPN steht, bevor Windows nach dem Passwort fragt. Nur der Modus
`certificate` erlaubt das, mit dem vom OpenVPN-Dienst gestarteten Profil: Für das VPN gibt es
keine Passwort- oder TOTP-Prüfung.

## Backup, Wiederherstellung, Klonen und Verschieben

Das Backup enthält:

- die Einstellungen, mit dem Zugang zu den Netzwerken hinter dem Hub und seiner Liste, ein-
  oder ausgeschaltet
- die PKI mit der Sperrliste
- die Konten mit ihrem Enddatum, ihren Rechten, dem Authenticator-Geheimnis, den verwendeten
  Codes und der VPN-Adresse
- den Anmeldeverlauf
- auf einem Knoten eines Hubs seinen Verbindungsschlüssel und sein Zertifikat

Eine Wiederherstellung, ein Klonen oder ein Verschieben führt `configure-module` erneut mit den
gespeicherten Einstellungen aus. Dabei werden das tun-Gerät, die Firewall-Zone und, bei einem Hub,
der öffentliche Port auf dem Zielknoten angelegt. Die CA ist dieselbe, so dass die bereits
versendeten Profile gültig bleiben. Sie funktionieren wieder, sobald der Hostname auf den neuen
Knoten zeigt. Wenn der Host eine IP-Adresse ist, die nicht zum neuen Knoten führt, entfernen Sie die
Konten, ändern Sie den Host und legen Sie die Konten dann neu an: Der Host ist
[gesperrt](#gesperrte-einstellungen), solange Konten vorhanden sind.

Auf demselben Knoten wie die ursprüngliche Instanz kann die Kopie nicht denselben Port und
dasselbe Netzwerk belegen. Sie bleibt gestoppt und protokolliert den Konflikt. Wird das
Original entfernt, startet die Kopie von selbst: Eine Wiederherstellung oder ein Verschieben
mit "replace" endet so. Entfernen Sie nach einem einfachen Klonen das Original oder ändern Sie
die Einstellungen der Kopie.

Ein Klon eines Knotens eines Hubs verwendet den Beitritt seines Originals nicht wieder: Lassen Sie
ihn erneut beitreten. Nach dem Klonen eines Hubs bleiben die Knoten beim Original: Lassen Sie sie
dem Klon beitreten, wenn Sie sie dort haben möchten. Ein Knoten, der vor seinem Hub
wiederhergestellt wird, bleibt gestoppt und startet, wenn der Hub konfiguriert ist.

## Deinstallation

```sh
remove-module --no-preserve roadwarrior1
```

Die Profile der Benutzer eines Hubs funktionieren nicht mehr.

## Fehlerbehebung

Ein Benutzer kann sich nicht verbinden:

- Prüfen Sie, dass der UDP-Port an den Knoten weitergeleitet wird und dass `host` zur
  öffentlichen Adresse aufgelöst wird.
- Lesen Sie den Abweisungsgrund im Anmeldeverlauf des Kontos.
- Lesen Sie die Protokolle des Moduls in der NS8-Oberfläche.
- `TLS handshake failed` in der App: Das Netzwerk blockiert möglicherweise das VPN, oder die
  App ist zu alt für **Post-Quantum-Schlüsselaustausch verlangen**.
  [Dieser Abschnitt](#den-post-quantum-schlüsselaustausch-verlangen) nennt den Befehl, der die
  abgewiesenen Apps zeigt. Wenn die App dort erscheint, aktualisiert der Benutzer sie, oder Sie
  schalten den Schalter aus. Sonst prüfen Sie zuerst das Netzwerk und den Server.
- `Linux can't add IPv6 to interface tun0` mit dem Befehl `openvpn`: IPv6 ist auf diesem System
  ausgeschaltet und `full_tunnel` ist eingeschaltet. Der Benutzer fügt die Option aus dem
  [Benutzerhandbuch](user-guide.md#linux-mit-dem-befehl-openvpn) hinzu.

Ein Benutzer verbindet sich, kann aber keine App öffnen:

- Führen Sie die Prüfungen aus dem [Benutzerhandbuch](user-guide.md#die-verbindung-prüfen)
  durch.
- Prüfen Sie unter Linux mit NetworkManager, dass die Verbindung das VPN nur für ihre eigenen
  Netzwerke verwendet, wenn `full_tunnel` ausgeschaltet ist, und für den gesamten Verkehr, wenn
  es eingeschaltet ist.
- Prüfen Sie, dass die Route der App das VPN-Netzwerk oder alle zulässt.

Ein NetworkManager-Benutzer bleibt verbunden, aber etwas funktioniert nicht. Der Benutzer
schaltet das VPN in beiden Fällen aus und wieder ein:

- Das Web funktioniert, aber die Firmen-Apps nicht: Das VPN hat nach einer Änderung von
  `full_tunnel` oder der Netzwerke hinter dem Hub seine Routen verloren, und der Verkehr
  verlässt das Gerät außerhalb des VPN. Ein Neustart des Hubs bewirkt selten dasselbe, siehe
  [Stabile VPN-Adressen](network.md#stabile-vpn-adressen).
- Nach einem langen Ausfall des Hubs funktioniert nichts, nicht einmal das Web: Das VPN hängt
  fest. Das passiert mit einem Hostnamen im Profil.

Ein Knoten zeigt auf der Seite Knoten eine unterbrochene Verbindung: Prüfen Sie, dass der Hub
läuft und dass das Cluster-VPN zwischen beiden Knoten funktioniert.

cluster-admin antwortet mit 403: Seine Route erlaubt nur das VPN-Netzwerk, und Sie sind
außerhalb des VPN oder das VPN ist ausgefallen. Verbinden Sie das VPN, oder öffnen Sie die
Route per SSH auf dem Leader wieder mit dem Befehl aus
[cluster-admin für das VPN vorbehalten](#cluster-admin-für-das-vpn-vorbehalten).
