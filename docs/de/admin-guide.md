# Administratorhandbuch

[English](../admin-guide.md) · [Français](../fr/admin-guide.md) · [Español](../es/admin-guide.md) · [Italiano](../it/admin-guide.md) · **Deutsch**

Dieses Handbuch ist für den NS8-Administrator, der das VPN betreibt. Die VPN-Benutzer haben ihr
eigenes [Benutzerhandbuch](user-guide.md). Der Weg der Pakete, die Anmeldung und das DNS werden
in [So funktioniert das Netzwerk](network.md) erklärt.

Die Beispiele verwenden den Hub `roadwarrior1` und einen zweiten Knoten mit `roadwarrior2`.

## Installation

Das Modul benötigt NethServer 8 Core 3.26.0 oder neuer. Ältere Core-Versionen können das
tun-Gerät unter Debian 13 nicht an einen rootless Container übergeben
(NethServer/ns8-core#1422). Es läuft unter Rocky Linux 9 und Debian 13.

```sh
add-module ghcr.io/stephdl/roadwarrior:latest 1
```

Die Ausgabe des Befehls liefert den Namen der Instanz, zum Beispiel `roadwarrior1`. Das Modul
lädt ein zweites Image, `ghcr.io/stephdl/roadwarrior-server`, das OpenVPN und dnsmasq ausführt.
Auf einem Knoten kann nur eine Instanz laufen.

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

So bauen Sie ein VPN für mehrere Knoten:

1. Installieren Sie auf jedem Knoten mit Apps, die Sie erreichen möchten, eine Instanz.
2. Konfigurieren Sie eine Instanz als Hub: Host, Port, Netzwerk und Anmeldemodus. Tun Sie dies
   zuerst: Ein Knoten kann nur einem Hub beitreten, der existiert.
3. Öffnen Sie auf jedem anderen Knoten die Einstellungen, wählen Sie **Knoten eines Hubs** und
   wählen Sie den Hub aus. Der Knoten tritt ihm mit einem Speichern bei.

Die Seite **Knoten** des Hubs listet seine Knoten auf, was jeder freigibt und den Zustand ihrer
Verbindung. Auf einem Knoten eines Hubs zeigen die Seiten Konten, Sitzungen und Knoten eine
Schaltfläche, die dieselbe Seite auf dem Hub öffnet.
Über die Befehlszeile:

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

- `mode`: `hub` (Standard) oder `spoke`, ein Knoten eines Hubs.
- `hub`: bei `spoke` die Instanz des Hubs, dem dieser Knoten beitritt, zum Beispiel
  `roadwarrior1`.
- `host`: Name oder Adresse, mit der sich die Clients verbinden. Beim ersten Mal schlägt die
  Seite Einstellungen den FQDN des Knotens vor. Verwenden Sie besser einen eigenen Namen, zum
  Beispiel `vpn.example.org`: siehe [DNS](#dns).
- `port`: UDP-Port, von 1024 bis 65535. Er muss auf dem Knoten frei sein. Leiten Sie ihn auf
  Ihrem Router an den Knoten weiter.
- `network`: privates IPv4-Netzwerk von /16 bis /28, zum Beispiel `10.8.0.0/24`. Der Hub belegt
  zusätzlich das benachbarte Netzwerk für die Verbindung der Knoten, hier `10.8.1.0/24`. Dieses
  Paar darf sich weder mit dem Netzwerk des Clusters noch mit einem Netzwerk des Knotens
  überschneiden, und beide Hälften müssen privat sein.
- `auth_mode`: `certificate`, oder `certificate_password`, um zusätzlich das Passwort der
  Benutzerdomäne zu prüfen.
- `user_domain`: die Benutzerdomäne, erforderlich bei `certificate_password`.
- `totp_required`: Konten ohne Authenticator abweisen. Erfordert `certificate_password`.
- `expose_samba`: die Ports des Samba-Domänencontrollers des Knotens öffnen und eine Route zu
  ihm an die Clients übertragen. Siehe
  [Ein Domänencontroller auf dem Hub-Knoten](#ein-domänencontroller-auf-dem-hub-knoten).
- `expose_ssh`: SSH von den VPN-Benutzern annehmen, auf den Ports, auf denen sshd antwortet.
- `full_tunnel`: nur auf einem Hub, den gesamten Verkehr der Benutzer über den Hub ins Internet
  senden. Die Seite Einstellungen nennt dies **Den gesamten Verkehr über den Hub senden**. Eine
  Anfrage ohne dieses Feld behält den gespeicherten Wert. Siehe
  [Der gesamte Verkehr über den Hub](#der-gesamte-verkehr-über-den-hub).
- `require_post_quantum`: nur auf einem Hub, nur die VPN-Apps annehmen, die den
  Post-Quantum-Schlüsselaustausch anbieten. Standardmäßig aus. Die Seite Einstellungen nennt
  dies **Post-Quantum-Schlüsselaustausch verlangen**, im Abschnitt **Verbindungssicherheit**.
  Eine Anfrage ohne dieses Feld behält den gespeicherten Wert. Siehe
  [Den Post-Quantum-Schlüsselaustausch verlangen](#den-post-quantum-schlüsselaustausch-verlangen).
- `lan_access`: nur auf einem Hub, die Netzwerke aus `lan_networks` für die Benutzer öffnen.
  `false` schließt sie und behält die Liste. `true` benötigt eine Liste, gesendet oder
  gespeichert. Eine Anfrage ohne dieses Feld behält den gespeicherten Wert. Die Seite
  Einstellungen nennt dies **Das lokale Netzwerk des Hubs für das VPN öffnen**. Siehe
  [Netzwerke hinter dem Hub](#netzwerke-hinter-dem-hub).
- `lan_networks`: nur auf einem Hub, die privaten Netzwerke hinter dem Hub-Knoten, die die
  Benutzer erreichen, zum Beispiel `["192.168.1.0/24"]`. Eine einzelne Adresse wird als /32
  gespeichert. Standardmäßig leer. Eine Anfrage ohne dieses Feld behält die gespeicherte Liste.
  Die Seite Einstellungen nennt dies **Zu öffnende Netzwerke oder Adressen**.

Eine Anfrage ohne ein Feld: `full_tunnel`, `require_post_quantum`, `lan_access` und
`lan_networks` behalten ihren gespeicherten Wert.
`totp_required`, `expose_samba` und `expose_ssh` werden auf false gesetzt. `user_domain` ist
bei `certificate_password` erforderlich: Ohne dieses Feld schlägt die Anfrage mit
`user_domain_required` fehl.

Was die VPN-Benutzer auf einem Knoten erreichen:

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
brechen kann. Eine ältere App verwendet `X25519`, und Verkehr, den jemand heute aufzeichnet,
könnte später gelesen werden.

Schalten Sie **Post-Quantum-Schlüsselaustausch verlangen** ein, im Abschnitt
**Verbindungssicherheit** der Seite Einstellungen. Der Benutzerserver weist dann zwei Arten von
Clients ab: eine App, die `X25519MLKEM768` nicht anbietet, und eine auf TLS 1.2 beschränkte
App. Apps, die mit einer OpenSSL-Version vor 3.5 gebaut wurden, gehören dazu, zum Beispiel die
von Debian 12 oder Ubuntu 24.04. Die abgewiesene App zeigt keinen brauchbaren Grund an,
höchstens `TLS handshake failed`. Informieren Sie die Benutzer, bevor Sie die Option
einschalten.

Die Änderung startet den Hub neu. Jede Sitzung und die Verbindung der Knoten werden einmal
unterbrochen und kommen dann zurück. Eine ältere App kann nicht zurückkommen. Die Benutzer
behalten ihr Profil: Senden Sie kein neues. Ein Speichern, das den Schalter nicht ändert,
startet nichts neu. Wird er ausgeschaltet, kann sich wieder jede App verbinden.

Listen Sie vor dem Einschalten die Verbindungen auf, die unterbrochen würden. Führen Sie diesen
Befehl auf dem Hub-Knoten aus:

```sh
journalctl -t ovpn-server -g "key agreement" | grep -v "key agreement: X25519MLKEM768"
```

Die abgewiesenen Clients erscheinen nicht in dieser Ausgabe, weil sie den Handshake nie
abschließen. Suchen Sie sie nach der Änderung im selben Journal:

```sh
journalctl -t ovpn-server -g "no suitable key share|no shared cipher"
```

`no suitable key share` ist eine auf X25519 beschränkte App. `no shared cipher` ist eine auf
TLS 1.2 beschränkte App. Die Verbindung der Knoten verlangt immer den Post-Quantum-Austausch,
mit oder ohne diesen Schalter.

### Ein Domänencontroller auf dem Hub-Knoten

Ein Domänencontroller kann auf demselben Knoten wie der Hub laufen, sogar auf der Hauptadresse
des Knotens. Ist `expose_samba` eingeschaltet, erreichen ihn die Benutzer über das VPN, und er
sieht ihre VPN-Adresse.

- Ein Domänencontroller auf einer Adresse der Hauptnetzwerkkarte des Knotens, der Hauptadresse
  oder einer zweiten: Auf dieser Adresse sind nur die Samba-Ports und Ping offen. SSH,
  cluster-admin auf 80 und 443, 9090 und 9100 bleiben geschlossen, auch wenn `expose_ssh`
  eingeschaltet ist.
- Ein Domänencontroller auf einer anderen Karte des Knotens oder auf einem anderen Knoten:
  Seine Adresse öffnet, was die obige Tabelle für einen Knoten auflistet. 80 und 443 sind
  offen, cluster-admin eingeschlossen, und SSH, wenn `expose_ssh` eingeschaltet ist. 9090 und
  9100 bleiben geschlossen. Das ist wie bisher.
- Ein Benutzer im Büro, in einem privaten Netzwerk, erhält keine Route zum Domänencontroller,
  wenn dieser zugleich die Adresse des Servers ist. Der Computer erreicht ihn direkt über das
  LAN. Der Realm wird weiterhin über das VPN aufgelöst.
- Wenn der Router des Büros die Quelle der Verbindungen verbirgt, die er aus dem Internet an
  den Hub weiterleitet, sieht jeder Benutzer wie ein Benutzer im Büro aus. Die Benutzer
  außerhalb erreichen dann diesen Domänencontroller nicht.
- Nachdem Sie einen Domänencontroller hinzugefügt oder seine Adresse geändert haben, speichern
  Sie die Einstellungen des Hubs erneut.

### Der gesamte Verkehr über den Hub

Ist `full_tunnel` eingeschaltet, erreichen die Benutzer das Internet über den Hub. Ihr Verkehr
verlässt ihn mit der öffentlichen Adresse des Hub-Knotens. Beachten Sie:

- Eine Änderung dieser Einstellung schließt jede VPN-Sitzung einmal. Ändern Sie sie, wenn
  niemand verbunden ist.
  - Der Befehl `openvpn` verbindet sich von selbst wieder, außer auf einem Linux-System mit
    ausgeschaltetem IPv6: Er bricht mit `Linux can't add IPv6 to interface tun0` ab, bis der
    Benutzer die Option aus dem [Benutzerhandbuch](user-guide.md) hinzufügt.
  - NetworkManager verbindet sich ohne seine Tunnelrouten neu. Er zeigt sich weiterhin als
    verbunden, und der gesamte Verkehr verlässt das Gerät außerhalb des VPN, bis der Benutzer
    das VPN aus- und wieder einschaltet.
  - Dasselbe wird beim Update auf diese Version erwartet, auf einem Hub, bei dem die
    Einstellung bereits eingeschaltet ist. Nicht getestet.
- Zum Internet hin wird kein Port gefiltert. Spam oder ein Angriff von einem infizierten Laptop
  geht mit der Adresse Ihres Knotens hinaus.
- Die Benutzer erreichen die Knoten wie bisher. Das LAN hinter dem Hub-Knoten bleibt
  geschlossen, außer Sie schalten `lan_access` mit seinen Netzwerken in `lan_networks` ein.
- Die Clients weisen IPv6 ab: Eine reine IPv6-Website öffnet sich nicht, eine Website mit
  beiden öffnet sich über IPv4.
- Die DNS-Anfragen gehen an den Resolver des Hubs. Windows-Clients erhalten außerdem
  `block-outside-dns`. Der Befehl `openvpn` unter Linux benötigt eine zusätzliche Option, die
  im Benutzerhandbuch steht.
- Nicht getestet: Windows, macOS, Telefone. NetworkManager, IPv6 eingeschlossen, wurde nicht
  auf einem echten Desktop getestet.

Wenn Sie die Einstellung ein- oder ausschalten, teilen Sie den Benutzern mit:

- Laden Sie ein neues Profil herunter. Bei eingeschalteter Einstellung enthält es `preresolve`,
  so dass der Client nach einem langen Ausfall von selbst zurückkommt. Bei ausgeschalteter
  Einstellung folgt der Client dem Hub, wenn sich dessen Adresse ändert.
- Mit NetworkManager: Entfernen Sie `never-default`, wenn die Einstellung eingeschaltet ist,
  und setzen Sie es wieder, wenn sie ausgeschaltet ist. Sonst verlässt der Verkehr das Gerät
  außerhalb des VPN, oder das Internet geht verloren. Das Benutzerhandbuch nennt die Befehle.
- Mit NetworkManager: Schalten Sie das VPN nach der Änderung aus und wieder ein.

Die Seite Einstellungen zeigt einen Fehler an, wenn der Ausgang eingeschaltet ist, seine Regeln
aber nicht geladen werden konnten. `get-configuration` gibt dann `exit_state` `closed` zurück:
Die Benutzer erreichen die Knoten, aber nicht das Internet. Lesen Sie die Protokolle des
Moduls, speichern Sie dann die Einstellungen erneut oder schalten Sie die Option aus. Die Werte
sind `off`, `open`, `closed` und `unknown`, siehe [So funktioniert das
Netzwerk](network.md#der-gesamte-verkehr-über-den-hub).

### Netzwerke hinter dem Hub

Schalten Sie `lan_access` ein und tragen Sie in `lan_networks` die Netzwerke des Hub-Knotens
ein, die die Benutzer erreichen dürfen, zum Beispiel einen Drucker oder ein NAS. Das
funktioniert mit ein- oder ausgeschaltetem `full_tunnel` und auf einer zweiten Netzwerkkarte
des Knotens. Wenn Sie nur den Internetausgang wollen, lassen Sie den Zugang ausgeschaltet.

Bei ausgeschaltetem Zugang arbeitet der Hub wie mit einer leeren Liste: keine Route, keine
Regel. Die Liste bleibt erhalten und kommt zurück, wenn der Zugang wieder eingeschaltet wird.
Der Zugang ist nur mit einer Liste eingeschaltet: `true` mit einer leeren Liste, oder ohne
gespeicherte Liste, schlägt mit `lan_networks_required` fehl.

Eine Anfrage ohne `lan_access` behält den gespeicherten Wert. Sie öffnet nie einen Zugang, der
ausgeschaltet wurde, auch wenn sie eine Liste sendet: Die Liste wird gespeichert und bleibt
geschlossen. Senden Sie `lan_access: true`, um ihn zu öffnen. Eine Anfrage mit
`lan_networks: []` und ohne `lan_access` schließt das LAN wie bisher. Vor dieser Einstellung
war ein Hub mit einer Liste offen: Nach dem Update ist die Einstellung eingeschaltet, und bei
einem Hub ohne Liste ist sie ausgeschaltet. Es ist nichts zu tun.

Unter der Liste zeigt die Seite Einstellungen für jedes private Netzwerk der Karten des
Hub-Knotens eine Schaltfläche an, solange die Liste es noch nicht enthält. Ein Klick fügt es
der Liste hinzu. Nichts wird gespeichert, bis Sie speichern. Auf einem gemieteten Server kann
dieses Netzwerk dem Anbieter und anderen Kunden gehören: Fügen Sie es nur hinzu, wenn Ihre
eigenen Geräte darin sind. Ein Knoten in einem Container hat keine eigene Karte und erhält
daher keine Schaltfläche: Geben Sie das Netzwerk ein.

Um zu einer älteren Version des Moduls zurückzukehren, leeren Sie zuerst die Liste. Eine ältere
Version kennt die Zugangseinstellung nicht und öffnet daher eine behaltene Liste.

- Die Geräte sehen die Adresse des Hub-Knotens, nicht die VPN-Adresse des Benutzers. Sie können
  die Benutzer nicht unterscheiden.
- Der Hub-Knoten und jeder Knoten dieses Hubs bleiben über das LAN geschlossen, auf jedem Port.
  Die Benutzer erreichen sie weiterhin wie bisher über das VPN. Eine Adresse, die einem Knoten
  später hinzugefügt wird, wird erst abgewiesen, nachdem die VPN-Unit dieses Knotens neu
  gestartet wurde oder nachdem der Knoten oder der Hub gespeichert wurde.
- Ein Cluster-Knoten, der kein Knoten dieses Hubs ist, wird wie jeder Computer des LAN
  erreicht, SSH eingeschlossen. Machen Sie ihn zu einem Knoten dieses Hubs, oder lassen Sie
  sein Netzwerk aus der Liste heraus.
- Der Router eines aufgeführten Netzwerks ist ebenfalls erreichbar, samt seiner
  Administrationsseite.
- Führen Sie die kleinsten Netzwerke auf, die Sie benötigen, bis hin zu einer einzelnen
  Adresse.
- Ein Benutzer, dessen Heimnetz dieselben Adressen wie ein aufgeführtes Netzwerk verwendet,
  erreicht nur eines von beiden. Wählen Sie besser ein Büronetzwerk, das zu Hause selten
  verwendet wird, nicht `192.168.0.0/24` oder `192.168.1.0/24`.
- Ein Benutzer im Büro, in einem aufgeführten Netzwerk, erhält keine Route zu diesem Netzwerk:
  Der Computer erreicht es direkt. Dasselbe gilt für einen Benutzer in einem anderen privaten
  Netzwerk des Büros, wenn die Serveradresse in einem aufgeführten Netzwerk liegt. Die
  Protokolle des Moduls nennen das Konto und die ausgelassene Route.
- Wenn der Router des Büros die Quelle der Verbindungen verbirgt, die er aus dem Internet an
  den Hub weiterleitet, sieht jeder Benutzer wie ein Benutzer im Büro aus und erhält keine
  Route zu diesem Netzwerk.
- Ein LAN-Name funktioniert nur, wenn der Hub-Knoten ihn auflöst. Ist `full_tunnel`
  ausgeschaltet, senden die Benutzer nur die Domänen der Apps an den Hub: Ein LAN-Name unter
  der übergeordneten Domäne des Knotens funktioniert, ein Name wie `printer.lan` nicht.
  Verwenden Sie die IP-Adresse. Ist `full_tunnel` eingeschaltet, funktioniert jeder Name, den
  der Knoten auflöst.

Bei einer Änderung der Liste bleiben die Benutzer verbunden. Ein entferntes Netzwerk wird
sofort geschlossen, offene Verbindungen eingeschlossen: Der Hub nimmt eine Antwort nur aus
einem Netzwerk an, das jetzt offen ist, so dass auch ein Gerät, das weiter sendet, etwa eine
Kamera, die Benutzer nicht mehr erreicht. Ein neues Netzwerk kommt bei der nächsten Verbindung
jedes Benutzers. Bitten Sie die NetworkManager-Benutzer, das VPN nach einer Änderung aus- und
wieder einzuschalten: Sonst verlieren sie bei der nächsten automatischen erneuten Verbindung
ihre VPN-Routen, und ihr Verkehr verlässt das Gerät außerhalb des VPN. Der Befehl `openvpn`
benötigt nichts.

Ein Speichern schlägt fehl, wenn der Hub seine Regeln nicht neu laden kann. Die alten Regeln
können dann noch geladen sein, so dass ein entferntes Netzwerk noch offen sein kann. Das
Protokoll sagt, was geladen ist, wenn der Hub es lesen kann, und `lan_state` und `exit_state`
zeigen es: `open` bei ausgeschaltetem Zugang oder leerer Liste, oder bei ausgeschaltetem
`full_tunnel`, bedeutet, dass die alten Regeln es noch annehmen. Lesen Sie die Protokolle des
Moduls und speichern Sie dann erneut.

Bevor Sie die Liste füllen, aktualisieren Sie die Instanz jedes Knotens dieses Hubs. Ein Knoten
veröffentlicht die Adressen seiner Maschine, damit der Hub sie abweisen kann. Solange ein
Knoten sie nicht veröffentlicht hat, bleibt das LAN für alle geschlossen. Der Internetausgang
und die Knoten bleiben offen.

Ein Knoten sendet seine Adressen an den Leader-Knoten. Ist der Leader ausgeschaltet, behält der
Hub bei einem Knoten, der eine neue Adresse erhält, die alte, so dass die neue Adresse über das
LAN antwortet. Speichern Sie nach einem Ausfall des Leaders die Einstellungen des Hubs, wenn
ein Knoten in der Zwischenzeit seine Adresse geändert hat.

`get-configuration` gibt `lan_access` zurück, true, wenn der Zugang eingeschaltet und die Liste
nicht leer ist. `lan_networks` ist die gespeicherte Liste, auch bei ausgeschaltetem Zugang: Sie
allein sagt nicht, dass das LAN offen ist. Lesen Sie `lan_access`, oder `lan_state` für die
geladenen Regeln. `node_networks` liefert die Netzwerke der Schaltflächen.

`lan_state` wird aus den geladenen Regeln gelesen:

- `off`: Der Zugang ist ausgeschaltet oder die Liste ist leer, und keine Regel nimmt ein
  Netzwerk an, oder die Instanz ist ein Knoten eines Hubs. Bei ausgeschaltetem Zugang zählen
  die Knoten nicht, die ihre Adressen nicht veröffentlicht haben.
- `open`: Die Regeln nehmen die aufgeführten Netzwerke an. Bei ausgeschaltetem Zugang oder
  leerer Liste hat ein fehlgeschlagenes Speichern die alten Regeln geladen gelassen: Speichern
  Sie erneut.
- `closed`: Der Hub konnte seine Regeln nicht laden, oder ein Knoten aus `lan_blocked_by` hat
  seine Adressen nicht veröffentlicht. Die Benutzer erreichen die Knoten, aber nicht das LAN.
  Lesen Sie die Protokolle des Moduls. Aktualisieren Sie für jeden genannten Knoten dessen
  Instanz, oder entfernen Sie ihn aus dem Hub, wenn er ihn verlassen hat. Speichern Sie dann
  die Einstellungen des Hubs erneut.
- `unknown`: Der Server ist gestoppt, oder seine Regeln sind noch nicht geladen.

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
letzten Anmeldung zurück. Außerdem gibt es `expires_at` zurück, leer ohne Enddatum, und
`expired`, true, sobald der Hub-Knoten es überschritten hat. `allow_internet` und `allow_lan`
sind die gespeicherten Rechte des Kontos, siehe unten.

- `remove-account` widerruft das Zertifikat und schließt die Sitzung.
- `disable-account` schließt die Sitzung und weist jede neue ab, in jedem Anmeldemodus. Das
  Zertifikat bleibt gültig, so dass `enable-account` den Zugriff mit demselben Profil
  wiederherstellt. Ein deaktiviertes Konto kann keinen Authenticator erhalten, bestätigen oder
  zurücksetzen und sein Zertifikat nicht erneuern.
- `renew-account` widerruft das Zertifikat, stellt ein neues aus und schließt die Sitzung. Der
  Authenticator und der Anmeldeverlauf bleiben erhalten. Das bereits versendete Profil
  funktioniert nicht mehr, senden Sie also das neue. Verwenden Sie dies, wenn ein Laptop
  verloren gegangen ist, das Konto aber bleiben muss.
- `kill-session` schließt die offene Sitzung und weist den Client an, sich zu beenden, statt
  sich neu zu verbinden. Das Sitzungstoken funktioniert ebenfalls nicht mehr, so dass der
  Benutzer Passwort und Code erneut eingibt. Es gibt `no_session` zurück, wenn das Konto nicht
  verbunden ist.

Wenn die offene Sitzung nicht geschlossen werden kann, schlagen diese vier Aktionen fehl, damit
Sie wissen, dass sie noch offen sein kann. `disable-account` und `renew-account` haben ihre
Änderung gespeichert: Führen Sie `kill-session` aus, um es erneut zu versuchen.
`remove-account` hat das Zertifikat widerrufen, behält aber das Konto: Führen Sie es erneut
aus.

Zertifikate und die Sperrliste sind 10 Jahre gültig, die CA 20 Jahre. Die Seite Status warnt 90
Tage, bevor die CA abläuft.

### Enddatum

Ein Konto kann ein Enddatum haben. Ab diesem Zeitpunkt wird das Konto in jedem Anmeldemodus
abgewiesen, wie ein deaktiviertes Konto. Ohne Datum gibt es keine Begrenzung, und ältere Konten
haben keines.

```sh
api-cli run module/roadwarrior1/add-account --data '{"name": "john", "expires_at": "2027-01-01T00:00:00Z"}'
api-cli run module/roadwarrior1/set-account-expiry --data '{"name": "john", "expires_at": "2027-07-01T00:00:00Z"}'
api-cli run module/roadwarrior1/set-account-expiry --data '{"name": "john", "expires_at": ""}'
```

- `expires_at` ist der erste Zeitpunkt der Abweisung, in UTC. Ab dieser Sekunde wird die
  Anmeldung abgewiesen. Der Server liest die Uhr des Hub-Knotens.
- Die Seite Konten fragt nach dem letzten Zugriffstag, in der Zeitzone des Browsers. Sie sendet
  die Mitternacht, die diesen Tag beendet.
- `set-account-expiry` benötigt beide Felder. Ein leeres `expires_at` entfernt das Datum. Ein
  fehlendes `expires_at` ist ein Fehler und ändert nichts.
- Ein Wert, der kein Datum wie das obige ist, wird mit `invalid_expires_at` abgewiesen. Ein
  Datum, das jetzt oder in der Vergangenheit liegt, wird mit `expires_at_past` abgewiesen. Das
  Senden des bereits gespeicherten Datums bewirkt nichts, auch bei einem vergangenen.
- Ein abgelaufenes Konto behält sein Zertifikat und sein Profil. Ein späteres Datum, oder kein
  Datum, lässt dasselbe Profil wieder eine Verbindung herstellen. Sie können ein abgelaufenes
  Konto weiterhin zuerst aktivieren, erneuern, für den Authenticator registrieren oder sein
  Profil herunterladen.
- `enable-account` ändert das Datum nicht. Ein deaktiviertes und abgelaufenes Konto wird als
  deaktiviert abgewiesen.

Was mit einer offenen Sitzung geschieht:

- Zum Enddatum schließt der Server die Sitzung. Der Client bemerkt es etwa eine Minute später,
  versucht es erneut und wird abgewiesen. Während dieser Minute sieht er verbunden aus, aber
  nichts wird übertragen.
- Ein früheres Datum, oder ein erstmals gesetztes Datum, schließt die offene Sitzung sofort,
  wie `disable-account`. Der Benutzer verbindet sich von Hand neu und erhält die neue Grenze.
  Im Passwortmodus gibt der Benutzer das Passwort erneut ein.
- Ein späteres Datum, oder kein Datum, behält die Sitzung. Sie wird dennoch zum alten Datum
  geschlossen, dann kommt der Client innerhalb von etwa einer Minute von selbst zurück.
- Wenn die offene Sitzung nicht geschlossen werden kann, schlägt `set-account-expiry` fehl und
  das Protokoll meldet es. Das Datum ist gespeichert, aber die Sitzung kann offen bleiben.
  Senden Sie dasselbe Datum erneut: Dann versucht die Aktion noch einmal, die Sitzung zu
  schließen. Ohne
  einen solchen Fehlschlag bewirkt dasselbe Datum erneut nichts.
- Ein Enddatum, das der Server nicht lesen kann, weist das Konto ab, mit `error` im
  Anmeldeverlauf. Das passiert, wenn `expires_at` von Hand in `accounts.json` geändert wurde,
  und dann zeigt `list-accounts` das Konto als abgelaufen an. Setzen Sie mit
  `set-account-expiry` ein neues Datum.

### Internet und lokales Netzwerk pro Konto

Jedes Konto hat zwei Rechte. `allow_internet` erlaubt ihm, über den Hub ins Internet zu gehen.
`allow_lan` erlaubt ihm, die Netzwerke hinter dem Hub zu erreichen. Beide sind bei einem neuen
Konto eingeschaltet, und bei jedem Konto, das vor diesen Rechten angelegt wurde.

```sh
api-cli run module/roadwarrior1/add-account --data '{"name": "john", "allow_internet": false}'
api-cli run module/roadwarrior1/set-account-rights --data '{"name": "john", "allow_internet": true, "allow_lan": false}'
```

- `add-account` nimmt beide Felder optional an. Ein fehlendes Feld erteilt das Recht.
- `set-account-rights` benötigt die drei Felder. Ein fehlendes Feld ist ein Fehler und ändert
  nichts. Ein unbekanntes Konto schlägt mit `account_not_found` fehl.
- Die Einstellungen des Hubs bleiben die Hauptschalter. Ein Recht gewährt nichts, solange
  `full_tunnel` oder `lan_access` ausgeschaltet ist. Das Recht bleibt erhalten und wirkt, wenn
  die Einstellung wieder eingeschaltet wird.
- `list-accounts` gibt die gespeicherten Rechte zurück, unabhängig von den Einstellungen des
  Hubs.
- Ein anderer Wert als `true` oder `false`, von Hand in `accounts.json` geschrieben, erteilt
  kein Recht. Das Modul protokolliert ihn. `set-account-rights` schreibt wieder einen sauberen
  Wert.

Was eine Änderung bei einer offenen Sitzung bewirkt:

- Ein entzogenes Recht schließt den Zugang sofort und schließt die Sitzung dieses Kontos. Die
  anderen Benutzer bleiben verbunden. Der Benutzer verbindet sich von Hand neu. Im
  Passwortmodus gibt der Benutzer das Passwort erneut ein. Das geschieht auch, wenn die
  Einstellung des Hubs ausgeschaltet ist.
- Ein erteiltes Recht behält die Sitzung. Es wirkt bei der nächsten Verbindung: Der Benutzer
  schaltet das VPN aus und wieder ein.
- Wenn die Sitzung nicht geschlossen werden kann, schlägt `set-account-rights` fehl und das
  Protokoll meldet es. Die Rechte sind gespeichert. Senden Sie dieselben Werte erneut: Diesmal
  wird die Sitzung geschlossen, wenn dem Konto das Recht noch fehlt. Ohne einen solchen
  Fehlschlag schließen dieselben Werte erneut niemanden. Sie schreiben auch die Rechte für den
  Server erneut.
- Es funktioniert auch bei gestopptem oder noch startendem Server: Dann ist keine Sitzung
  offen.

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

Wenn der Hub die Rechte bei einer Anmeldung nicht lesen oder anwenden kann, erreicht das Konto
nur die Knoten, und das Protokoll des Servers sagt warum. Wenn der Hub nicht feststellen kann,
ob die VPN-Adresse noch ein Recht ihres letzten Benutzers hält, weist er die Anmeldung mit
`error` im Anmeldeverlauf ab.

Die Rechte stehen in `accounts.json`, so dass Backup, Wiederherstellung, Klonen und Verschieben
sie behalten. Ein Downgrade auf eine Version ohne sie gibt jedem Konto beide Rechte zurück.

### Profil

Auf der Seite Konten liefert **Profil herunterladen** die Datei `NAME@HOST.ovpn`.
**ZIP-Archiv herunterladen** liefert eine Zip-Datei mit demselben Profil, den Schlüsseln als
separate Dateien (`ca.crt`, `NAME.crt`, `NAME.key`, `tls-crypt.key`) und einem zweiten Profil,
`NAME@HOST-separate-files.ovpn`, das auf sie verweist. Verwenden Sie das Archiv für einen
Client, der jede Datei einzeln verlangt, wie die Netzwerkeinstellungen von GNOME.

Das Profil enthält die CA, das Client-Zertifikat und den Schlüssel sowie den
tls-crypt-Schlüssel. Routen und DNS-Einstellungen sind nicht darin: Der Server überträgt sie
bei jeder Verbindung. Im Passwortmodus fragt es nach dem Benutzernamen und dem Passwort. Der
Authenticator-Code steht nicht im Profil: Der Server fragt danach, wenn das Konto einen
Authenticator hat, so dass das Profil auch dann weiter funktioniert, wenn später ein
Authenticator eingerichtet wird.

Im Zertifikatsmodus gewährt das Profil allein den Zugriff. Senden Sie es über einen sicheren
Kanal. Geben Sie dem Benutzer das [Benutzerhandbuch](user-guide.md) dazu.

Über die Befehlszeile:

```sh
api-cli run module/roadwarrior1/download-client-config --data '{"name": "john"}'
```

`download-client-config` und `enroll-totp` verschlüsseln ihre Ausgabe für den Browser, der
einen `public_key` sendet, so wie es die Oberfläche tut. Der Core bewahrt die Ausgabe von Tasks
einige Stunden in Redis auf, und dort landet nur Chiffretext. Ohne `public_key` ist die Ausgabe
Klartext, und Redis repliziert sie auf jeden Knoten, mitsamt dem Client-Schlüssel oder dem
TOTP-Geheimnis. Verwenden Sie diese Form nur zur Fehlersuche.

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
api-cli run module/roadwarrior1/get-login-history --data '{"name": "john"}'
api-cli run module/roadwarrior1/get-login-history --data '{}'
```

Drei optionale Felder grenzen das Ergebnis ein und schützen es:

- `from`: erste Sekunde des Zeitraums, in Sekunden seit 1970. Ein Ereignis zu diesem Zeitpunkt
  wird zurückgegeben.
- `to`: Ende des Zeitraums, in Sekunden seit 1970. Ein Ereignis zu diesem Zeitpunkt wird nicht
  zurückgegeben.
- `public_key`: RSA-OAEP-Schlüssel im Format SPKI, base64. Die Ausgabe ist dann nur `sealed`,
  mit `encoding` auf `gzip` gesetzt: Der Verlauf wird mit gzip komprimiert und dann
  verschlüsselt. Darin ist weder ein Name noch eine Adresse lesbar.

```sh
api-cli run module/roadwarrior1/get-login-history --data '{"name": "john", "from": 1767225600, "to": 1769904000}'
```

Er gibt die Anmeldungen, die Abmeldungen und die abgewiesenen Versuche zurück, die neuesten
zuerst. Eine Abmeldung enthält die Sitzungsdauer und das Datenvolumen. Eine Abweisung enthält
einen Grund: `wrong_password`, `wrong_code`, `challenge_expired`, `code_reused`,
`account_disabled`, `account_expired`, `totp_not_enrolled`, `certificate_mismatch` oder
`error`.

Diese Fehler beenden die Aktion: `invalid_period`, wenn `from` nicht kleiner als `to` ist,
`invalid_public_key` bei einem Schlüssel, der kein RSA-Schlüssel mit 2048 Bit oder mehr ist,
`server_not_running` mit einem Schlüssel bei gestopptem Server, und `history_too_large`, wenn
das versiegelte Ergebnis über 7,5 MB gzip liegt. Nichts wird stillschweigend abgeschnitten:
Wählen Sie einen kürzeren Zeitraum. Ein fehlgeschlagenes Lesen des Verlaufs lässt die Aktion
ebenfalls fehlschlagen. Ohne Schlüssel liefert ein gestoppter Server eine leere Liste.

Ohne `public_key` bleibt der Verlauf im Klartext stundenlang in Redis, verwenden Sie diese Form
daher nur zur Fehlersuche als root.

Der Verlauf bewahrt die Ereignisse eines Jahres auf. Eine stark genutzte Instanz bewahrt
weniger auf: Wenn die Datei 32 MB überschreitet, bleiben nur die letzten 100000 Ereignisse.

Die Schaltfläche **Anmeldeverlauf herunterladen** der Seite Konten öffnet ein Fenster zur Wahl
des Zeitraums. Es beginnt mit den letzten 30 Tagen, heute eingeschlossen, und nichts wird
heruntergeladen, bis Sie auf **JSON herunterladen** klicken. Beide Tage sind vollständig
eingeschlossen, in der Zeitzone des Browsers. Leeren Sie ein Datum, um diese Seite offen zu
lassen. Sind beide Daten leer, erhalten Sie alles, was der Server aufbewahrt: höchstens ein
Jahr, und weniger auf einem stark genutzten Server. Ist das Ergebnis zu groß, zeigt das Fenster
eine Meldung neben den Daten an: Wählen Sie einen kürzeren Zeitraum und versuchen Sie es
erneut. Der Download ist auf die gleiche Weise verschlüsselt, und die JSON-Datei ändert sich
nicht. Das Fenster eines einzelnen Kontos hat seinen eigenen Datumsfilter und ändert sich
nicht.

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
`tls-crypt unwrapping failed`. Ihre Quelladresse kann gefälscht sein, fügen Sie daher Ihre
festen Adressen der Allowlist von CrowdSec hinzu. Die Benutzer hinter einer öffentlichen
Adresse teilen sich dieselbe Sperre.

## Sitzungen

Die Seite **Sitzungen** listet die offenen Sitzungen auf, aktualisiert sich alle 30 Sekunden
und kann eine davon trennen. `get-vpn-status` gibt zurück, ob der Server läuft, die offenen
Sitzungen und das Ablaufdatum der CA.

## DNS

Der Hub betreibt einen Resolver auf der ersten Adresse des VPN-Netzwerks, zum Beispiel
`10.8.0.1`. Er beantwortet die Hostnamen der HTTP-Routen jedes Knotens des Hubs mit der Adresse
dieses Knotens im VPN. Den Samba-Realm jedes freigegebenen Domänencontrollers leitet er an
diesen Controller weiter. Andere Namen gehen an den Resolver des Hub-Knotens.

Der Host des VPN-Servers wird nie über das VPN beantwortet, so dass sich ein Client immer neu
verbinden kann, außer wenn `full_tunnel` eingeschaltet ist: Dann fragt der Client jeden Namen
über das VPN ab. Ein bei eingeschaltetem `full_tunnel` erstelltes Profil löst den Host auf,
bevor es sich verbindet, und benötigt daher den VPN-Resolver nicht, um zurückzukommen.
Verwenden Sie dafür einen eigenen Namen, zum Beispiel `vpn.example.org`. Ist es der FQDN des
Knotens, bleibt cluster-admin unter diesem Namen außerhalb des Tunnels.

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
Freigaben und die Gruppenrichtlinien funktionieren von dort aus.

Eine Netzwerkanmeldung vor der Sitzung, für einen neuen Benutzer oder ein abgelaufenes
Passwort, erfordert, dass das VPN steht, bevor Windows nach dem Passwort fragt. Nur der Modus
`certificate` erlaubt das, mit dem vom OpenVPN-Dienst gestarteten Profil. Der Beitritt eines
Computers zur Domäne über das VPN ist nicht getestet.

## Backup, Wiederherstellung, Klonen und Verschieben

Das Backup enthält die Einstellungen, die PKI mit der Sperrliste, die Konten mit ihrem Enddatum
und ihren Rechten, die Authenticator-Geheimnisse, die verwendeten Codes, den Anmeldeverlauf und
die VPN-Adresse jedes Kontos. Ein Knoten eines Hubs behält außerdem seinen Verbindungsschlüssel
und sein Zertifikat. Der Zugang zu den Netzwerken hinter dem Hub und seine Liste bleiben
erhalten, ein- oder ausgeschaltet.

Eine Wiederherstellung, ein Klonen oder ein Verschieben führt `configure-module` erneut mit den
gespeicherten Einstellungen aus. Dabei werden das tun-Gerät, die Firewall-Zone und, bei einem
Hub, der öffentliche Port auf dem Zielknoten angelegt. Die CA ist dieselbe, so dass die bereits
versendeten Profile gültig bleiben. Sie zeigen auf den alten Host, bis der Hostname auf den
neuen Knoten zeigt.

Auf demselben Knoten wie die ursprüngliche Instanz kann die Kopie nicht denselben Port und
dasselbe Netzwerk belegen. Sie bleibt gestoppt und protokolliert den Konflikt. Wird das
Original entfernt, startet die Kopie von selbst: Eine Wiederherstellung oder ein Verschieben
mit "replace" endet so. Entfernen Sie nach einem einfachen Klonen das Original oder ändern Sie
die Einstellungen der Kopie.

Ein Klon eines Knotens eines Hubs verwendet den Beitritt seines Originals nicht wieder: Lassen
Sie ihn erneut beitreten. Ein Knoten, der vor seinem Hub wiederhergestellt wird, bleibt
gestoppt und startet, wenn der Hub konfiguriert ist.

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

Ein Benutzer verbindet sich, kann aber keine App öffnen:

- Führen Sie die Prüfungen aus dem [Benutzerhandbuch](user-guide.md#die-verbindung-prüfen)
  durch.
- Prüfen Sie unter Linux mit NetworkManager, dass die Verbindung das VPN nur für ihre eigenen
  Netzwerke verwendet, wenn `full_tunnel` ausgeschaltet ist, und für den gesamten Verkehr, wenn
  es eingeschaltet ist.
- Prüfen Sie, dass die Route der App das VPN-Netzwerk oder alle zulässt.

Ein Benutzer bleibt nach einer Änderung von `full_tunnel` verbunden, das Web funktioniert, aber
die Firmen-Apps nicht: Unter Linux mit NetworkManager hat das VPN seine Routen verloren, und
der Verkehr verlässt das Gerät außerhalb des VPN. Schalten Sie es aus und wieder ein. Ein
Neustart des Hubs bewirkt dasselbe nur, wenn das Konto eine andere VPN-Adresse erhält, was
selten ist: siehe [Stabile VPN-Adressen](network.md#stabile-vpn-adressen).

Ein Benutzer bleibt nach einem langen Ausfall des Hubs verbunden, und nichts funktioniert,
nicht einmal das Web: Unter Linux mit NetworkManager und einem Hostnamen im Profil hängt das
VPN fest. Schalten Sie es aus und wieder ein.

Ein Linux-Benutzer des Befehls `openvpn` kann sich nach dem Einschalten von `full_tunnel` nicht
verbinden, mit `Linux can't add IPv6 to interface tun0`: IPv6 ist auf diesem System
ausgeschaltet. Der Benutzer fügt die Option aus dem
[Benutzerhandbuch](user-guide.md#linux-mit-dem-befehl-openvpn) hinzu.

Ein Benutzer kann sich nach dem Einschalten von **Post-Quantum-Schlüsselaustausch verlangen**
nicht verbinden, mit `TLS handshake failed` in der App: Die App kann zu alt sein, oder das
Netzwerk blockiert das VPN. Das Journal des Hubs enthält bei einer zu alten App
`no suitable key share` oder `no shared cipher`. Dann aktualisiert der Benutzer die App, oder
Sie schalten den Schalter aus. Ohne diese Zeilen prüfen Sie zuerst das Netzwerk und den Server.
Siehe [Den Post-Quantum-Schlüsselaustausch verlangen](#den-post-quantum-schlüsselaustausch-verlangen).

Ein Knoten zeigt auf der Seite Knoten eine unterbrochene Verbindung: Prüfen Sie, dass der Hub
läuft und dass das Cluster-VPN zwischen beiden Knoten funktioniert.

cluster-admin antwortet mit 403: Seine Route erlaubt nur das VPN-Netzwerk, und Sie sind
außerhalb des VPN oder das VPN ist ausgefallen. Verbinden Sie das VPN, oder öffnen Sie die
Route per SSH auf dem Leader wieder mit dem Befehl aus
[cluster-admin für das VPN vorbehalten](#cluster-admin-für-das-vpn-vorbehalten).
