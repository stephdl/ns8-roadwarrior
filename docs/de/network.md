# So funktioniert das Netzwerk

[English](../network.md) · [Français](../fr/network.md) · [Español](../es/network.md) · [Italiano](../it/network.md) · **Deutsch**

Diese Seite ist für die Entwickler des Moduls. Um das VPN zu betreiben, lesen Sie das [Administratorhandbuch](admin-guide.md).

Sie erklärt den Weg eines VPN-Clients, vom Internet bis zu den Web-Apps des Knotens und zu den anderen Knoten des Clusters.

Eine Instanz ist ein Hub, das ist der Standard, oder ein Knoten eines Hubs, ein Spoke. Ein Hub ohne Knoten stellt die Apps seines eigenen Knotens bereit. Zu den anderen Knoten siehe [Ein Hub und seine Knoten](#ein-hub-und-seine-knoten).

## Die Bestandteile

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

Das Modul läuft rootless und kann daher weder Netzwerkgeräte noch Firewall-Regeln auf dem Knoten erzeugen. Stattdessen bittet es den Core darum:

- `add_tun` legt das tun-Gerät des Spoke mit seiner Adresse auf der Verbindung an, zum Beispiel `10.8.1.2/23`.
- `add_custom_zone` legt das tun-Gerät in eine eigene firewalld-Zone. Diese Zone öffnet nur die Ports, die die Clients benötigen.
- `add_public_service` öffnet den UDP-Port der Instanz auf der öffentlichen Seite.

Der Benutzerserver, der Verbindungsserver und der Resolver laufen in einem privaten Netzwerk-Namespace, der dem Modul gehört. Dort erzeugen sie ihre eigenen tun-Geräte und leiten Pakete zwischen ihnen weiter. Der Spoke läuft im Netzwerk des Hosts und erhält sein tun-Gerät vom Core. Er konfiguriert selbst weder Adressen noch Routen (`ifconfig-noexec`, `route-noexec`).

## Eine Anmeldung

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

Im Zertifikatsmodus entfallen die Schritte mit Passwort und Code: Das Zertifikat allein gewährt den Zugriff.

Der Zustand der Abfrage besteht 3 Minuten und funktioniert nur einmal.

`ovpn-connect` läuft bei jeder neuen Sitzung, in beiden Modi. Bei einem Konto mit Enddatum schreibt es `session-timeout` in die Optionen der Sitzung auf dem Server: die verbleibenden Sekunden, höchstens
2147483647. Der Server schließt die Sitzung am Ende. Ein Wert von 0 oder weniger, oder oberhalb dieser Obergrenze, würde die Sitzung ohne Begrenzung öffnen, daher wird ein Konto ohne verbleibende Zeit stattdessen abgewiesen.

`session-timeout` wird nicht an den Client übertragen. Die Zahl ändert sich bei jeder Anmeldung, und ein Client, der geänderte Optionen abruft, schließt sein tun-Gerät und öffnet es neu, wenn er sich neu verbindet: NetworkManager verliert dann seine Routen. Deshalb erfährt der Client vom Ende erst, wenn sein Ping eine Zeitüberschreitung erreicht, etwa eine Minute später. Er versucht es erneut und wird abgewiesen.

Auch das Sitzungstoken wird gegen das Enddatum geprüft: Eine erneute Verbindung oder eine Neuaushandlung nach dem Ende wird abgewiesen, mit `account_expired` im Anmeldeverlauf.

Die Enddaten stehen in `/run/ovpn/expiry.json`. Eine fehlende Datei bedeutet kein Datum. Eine Datei, die der Server nicht lesen kann, oder ein Wert, der für dieses Konto keine ganze Zahl ist, weist die Anmeldung mit `error` ab: Ein Fehler darf ein abgelaufenes Konto nicht ohne Begrenzung einlassen. Die anderen Konten sind von einem fehlerhaften Wert nicht betroffen.

### Der Schlüsselaustausch

Der Benutzertunnel nimmt den besten Schlüsselaustausch, den beide Seiten kennen. Mit einem aktuellen Client ist das `X25519MLKEM768`. Ein älterer Client verwendet `X25519` oder TLS 1.2.

Ist **Post-Quantum-Schlüsselaustausch verlangen** eingeschaltet, erhält der Benutzerserver die Zeile `tls-groups X25519MLKEM768`. Ein Client ohne diesen Schlüsselaustausch scheitert beim Handshake: `no suitable key share` bei X25519, `no shared cipher` bei TLS 1.2. Ist der Schalter aus, ist die Zeile nicht vorhanden. Die Verbindung zwischen den Knoten hat sie immer.

## Wohin die Pakete gehen können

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

Standardmäßig erreicht ein Client die Dienste der Knoten, die dem Hub beigetreten sind, und sonst nichts. Seine Standardroute bleibt in seinem eigenen Netzwerk, so dass sein Internetverkehr nicht ins VPN gelangt. `full_tunnel` öffnet das Internet, und `lan_access` mit einem Netzwerk in `lan_networks` öffnet das LAN.

Die Zone des Knotens leitet nie weiter, und ein rootless Modul kann keine firewalld-Policy hinzufügen. Daher werden das Internet und das LAN aus dem Hub-Pod heraus erreicht: Er maskiert die Benutzer ohne firewalld hinter der Adresse des Hub-Knotens.

Der Ausgang weist die Adressen des Hub-Knotens ab, die bei jedem Start, jedem Speichern und jedem Ereignis gelesen werden: Eine später hinzugefügte Adresse wird erst ab dann abgewiesen, und ein Speichern der Einstellungen wendet dies sofort an. Das Gateway und die Nachbarn des Knotens werden nur abgewiesen, wenn sie in einem privaten Netzwerk liegen.

SSH eines Knotens wird aus dem VPN standardmäßig abgelehnt. Ein freigegebener Samba-DC erhält eine Route zu seiner Adresse, die oft die LAN-Adresse des Knotens ist. SSH zu dieser Adresse gelangt dann ins VPN und schlägt fehl, während SSH zur öffentlichen Adresse weiterhin funktioniert. "SSH für das VPN öffnen", auf jedem Knoten eingestellt, nimmt SSH von den VPN-Benutzern an. Es öffnet kein SSH auf der Adresse eines DC, die der Hub-Pod belegt, siehe [Ein Samba-DC auf einer Adresse des Hub-Knotens](#ein-samba-dc-auf-einer-adresse-des-hub-knotens). Das Modul findet den Port von sshd unter den Ports, die die Firewall des Knotens öffnet: Es behält diejenigen, die mit einer SSH-Begrüßung antworten, oder 22/tcp, wenn keiner antwortet. Ein später verschobener Port wird beim nächsten Speichern der Einstellungen übernommen.

### Ein Samba-DC auf einer Adresse des Hub-Knotens

Der Hub-Pod läuft mit pasta, das jede Adresse der Hauptnetzwerkkarte des Knotens in den Pod kopiert. Ein DC auf einer dieser Adressen, der Hauptadresse oder einer zweiten, ist dann für den Pod lokal: Der Pod nimmt dessen Verkehr als seinen eigenen an und reicht ihn nie an den Knoten weiter. Ein DC auf einer anderen Karte oder auf einem anderen Knoten ist nicht im Pod und nimmt seine Verbindungsroute. Seine Adresse öffnet, was die Zone des Knotens öffnet: die Samba-Ports, 80 und 443 mit cluster-admin, 53 und SSH mit "SSH für das VPN öffnen". 9090 und 9100 bleiben geschlossen.

`ovpn-firewall` findet die lokalen DCs: die Adressen aus `S2S_ROUTES`, die `ip -4 addr` im Pod anzeigt. Für jede fügt es ip-Regeln hinzu, so dass der Benutzer über die Verbindung zum DC gelangt:

| Pref | Regel | Aufgabe |
| --- | --- | --- |
| 50 | zum DC, von `tunrw`: Tabelle `main`, nur eine /32-Route | der Benutzer geht zur Verbindung |
| 51 | dasselbe von `lo` | der Resolver des Pods und die Quellenprüfung der Antworten |
| 52 | zum DC, von `tunrw`: unreachable | keine Verbindungsroute, kein Weg nach draußen |
| 100 | Tabelle `local`, von pref 0 verschoben | die obigen Regeln müssen zuerst kommen |

Ohne einen solchen DC behält der Pod die Standardregeln 0, 32766 und 32767.

Die Forward-Chain filtert diesen DC vor der Regel, die die Verbindung akzeptiert. In Richtung Verbindung akzeptiert sie die Samba-Ports des Moduls, `FW_DC_TCP_PORTS` und `FW_DC_UDP_PORTS` in `firewall.env`, und Ping. Den Rest weist sie ab: SSH, cluster-admin auf 80 und 443, 9090, 9100. Der DC sieht die VPN-Adresse des Benutzers, weil das Masquerading die Verbindung auslässt. Die DC-Regeln stehen vor der Chain `exit`, so dass `node_addrs` den DC nie erfasst.

Ein Fehlschlag lässt den DC geschlossen, nie offen:

- Die Regeln werden in dieser Reihenfolge geöffnet: Filter, 52, 100, 0 entfernen, 51, 50. Geschlossen werden sie in der Reihenfolge 50, 51, 52, dann kommt pref 0 zurück, bevor 100 entfernt wird.
- Wenn die Basisregeln fehlschlagen, ändert sich keine ip-Regel. Wenn ein `ip`-Befehl fehlschlägt, protokolliert das Skript eine Zeile und endet mit 0: Das VPN startet ohne diesen DC.
- Solange der Verbindungsserver ausgefallen ist, ist der DC nicht erreichbar.

Die Regeln folgen dem DC bei jedem Start, Speichern und Ereignis, und ein neues `tunrw` übernimmt sie erneut. Eine bereits richtige Regel wird nie entfernt, so dass die offenen Verbindungen bestehen bleiben. Der Benutzerserver und der Verbindungsserver führen das Skript beim Start des Pods gleichzeitig aus: Eine Sperre in `/etc/openvpn/run` lässt sie aufeinander warten.

### Der gesamte Verkehr über den Hub

Ist `full_tunnel` eingeschaltet, überträgt der Hook `client-connect` diese Zeilen an jede Sitzung eines Kontos mit dem Internetrecht:

```
redirect-gateway def1 ipv6
ifconfig-ipv6 fdc8:5e1b:7d30::2/64 fdc8:5e1b:7d30::1
block-ipv6
```

Der Hub routet nur IPv4. Diese Zeilen leiten auch den IPv6-Verkehr des Clients in den Tunnel, wo der Client ihn verwirft, so dass er das Gerät nicht außerhalb des VPN verlässt. Die IPv6-Adresse ist eine private Adresse, für jeden Client dieselbe: Sie hält nur die Routen, nichts wird je dorthin geroutet, und der Server hat keinen IPv6-Pool. Ein Name mit sowohl einer IPv4- als auch einer IPv6-Adresse wird über IPv4 geöffnet: Die Quelle der IPv6-Route wäre die private Tunneladresse, so dass der Resolver des Systems IPv4 an die erste Stelle stellt.

Was mit einem IPv6-Paket geschieht:

- OpenVPN 2.5 bis 2.7: Es gelangt in den Tunnel, und der Client verwirft es sofort.
- OpenVPN 2.4 kennt `block-ipv6` nicht: Das Paket erreicht den Hub, der es verwirft. Der Client wartet, es gelangt nichts nach außen.
- Ein Client mit ausgeschaltetem IPv6 unter Linux verweigert die Sitzung: `Linux can't add IPv6 to interface tun0`. Der Hub kann das nicht erkennen. Der Benutzer fügt `--pull-filter ignore ifconfig-ipv6` hinzu und entfernt es wieder, wenn IPv6 eingeschaltet wird: Ohne die Tunneladresse setzt der Client keine IPv6-Route, und IPv6 verlässt das Gerät außerhalb des Tunnels.
- NetworkManager: Das Paket wird ebenfalls verworfen, und er verbindet sich bei ausgeschaltetem IPv6. In einem Container getestet, nicht auf einem echten Desktop.

Ein Windows-Client erhält außerdem `block-outside-dns`, so dass Windows seine anderen Resolver nicht fragen kann. Der Hook liest die Plattform, die der Client sendet, `IV_PLAT`. Nur `win` erhält die Option: Andere Systeme protokollieren einen Optionsfehler. Ein Client, der keine Plattform sendet, erhält sie nicht, und bei ihm können DNS-Anfragen am VPN vorbeigehen. Der Hook protokolliert eine Zeile mit dem Kontonamen.

`get-configuration` gibt `exit_state` zurück, zu seinen Werten siehe das [Administratorhandbuch](admin-guide.md#der-gesamte-verkehr-über-den-hub). Es liest `ovpn-firewall status` im Benutzerserver, das keine Regel ändert. Dieses gibt eine JSON-Zeile aus, zum Beispiel `{"exit": "open", "lan": "closed"}`. `exit` ist `open`, wenn die Regel mit dem Zähler `exit_accepted` geladen ist, `lan`, wenn die Regel mit `lan_accepted` geladen ist. Beide sind `unknown`, wenn die Regeln nicht gelesen werden können.

### Netzwerke hinter dem Hub

Das [Administratorhandbuch](admin-guide.md#netzwerke-hinter-dem-hub) erklärt die Einstellungen. Dieser Teil erklärt die Regeln.

Die Forward-Chain des Hub-Pods filtert [einen DC auf einer Adresse des Hub-Knotens](#ein-samba-dc-auf-einer-adresse-des-hub-knotens) und akzeptiert dann den Verkehr der Verbindung. Dann springt sie in die Chain `exit`, in dieser Reihenfolge:

1. Antworten an die Benutzer. Verwerfen, was von `node_addrs` oder aus dem Cluster-VPN kommt. Akzeptieren von einem aufgeführten Netzwerk an eine Adresse aus `lan_users`. Bei eingeschaltetem `full_tunnel` Akzeptieren von jeder Adresse außerhalb der privaten und speziellen Bereiche an eine Adresse aus `internet_users`. Ein Gerät eines entfernten Netzwerks, das weiter sendet, wird also beim Neuladen verworfen: Sein conntrack-Eintrag hält es nicht offen.
2. Adressen in `node_addrs`: abweisen.
3. Das Cluster-VPN: abweisen.
4. Von einer Adresse aus `lan_users` im VPN-Netzwerk zu einem Netzwerk aus `lan_networks`, nicht in Richtung der Tunnel: akzeptieren, Zähler `lan_accepted`. Nur mit einer Liste und eingeschaltetem Zugang.
5. Private und spezielle Bereiche: abweisen.
6. Der Rest, das Internet, von einer Adresse aus `internet_users` im VPN-Netzwerk: akzeptieren, Zähler `exit_accepted`. Nur bei eingeschaltetem `full_tunnel`.

Die Policy verwirft, was übrig bleibt. Ist also nur das LAN geöffnet, wird das Internet verworfen.

`node_addrs` enthält die Adressen des Hub-Knotens sowie die Adressen jedes Knotens des Hubs und jedes freigegebenen Samba-DC, die innerhalb eines aufgeführten Netzwerks liegen. Eine öffentliche Adresse eines Knotens bleibt über den Internetausgang erreichbar.

Die Wege im Pod:

| Ziel | Route im Pod | Ergebnis |
| --- | --- | --- |
| Ein Gerät im Haupt-LAN | direkt verbundene Route auf der Schnittstelle des Pods | akzeptiert, maskiert, pasta öffnet die Verbindung vom Knoten aus |
| Ein Gerät hinter einer zweiten Karte | Standardroute des Pods | akzeptiert, der Knoten wählt die Karte, das Gerät sieht die Adresse des Knotens auf dieser Karte |
| Ein DC eines Knotens, in einem aufgeführten LAN | seine /32 auf der Verbindung hat Vorrang vor der LAN-Route | durch die Verbindungsregel akzeptiert, der DC sieht die VPN-Adresse |
| Derselbe DC, Verbindung unterbrochen | die LAN-Route | abgewiesen, er steht in `node_addrs` |
| Ein DC des Hub-Knotens, Verbindung unterbrochen | pref 52 | nicht erreichbar |
| SSH oder 9100 eines Knotens, über seine LAN-Adresse | die LAN-Route | abgewiesen, er steht in `node_addrs` |

#### Wenn die Regeln nicht geladen werden können

Die Chains `exit` und `exit_nat` werden in einer Transaktion geladen, wenn `full_tunnel` eingeschaltet oder die Liste nicht leer ist.

- Schlägt sie fehl, wird `exit` geleert: Das LAN und das Internet werden geschlossen, die Knoten bleiben über die Verbindung offen.
- Schlagen die Basisregeln fehl, wird `exit` ebenfalls geleert, und die Knoten behalten die zuvor geladenen Forward-Regeln. `configure-module` schlägt mit einem Fehler im Protokoll fehl. Ereignisse und `add-spoke` protokollieren ihn nur.
- Ein Neuladen kann auch fehlschlagen, bevor sich irgendeine Regel ändert: `podman exec` schlägt fehl, `s2s.env` fehlt, oder das Leeren schlägt fehl. Die alten Regeln können dann noch geladen sein, so dass ein entferntes Netzwerk noch offen sein kann. Der Fehler sagt das, mit dem geladenen Zustand, wenn der Hub ihn lesen kann. `lan_state` und `exit_state` zeigen es ebenfalls, siehe [Zustand des LAN](admin-guide.md#zustand-des-lan).

#### An die Benutzer übertragene Routen

Der Hook `client-connect` überträgt an ein Konto mit dem LAN-Recht eine Route je aufgeführtem Netzwerk, bei ein- oder ausgeschaltetem `full_tunnel`. Er lässt eine Route aus, die das VPN unterbrechen oder den Benutzer von seinem eigenen LAN trennen würde, und protokolliert sie mit dem Kontonamen:

- Ein Netzwerk, das `trusted_ip` enthält, die Adresse, von der aus sich der Benutzer verbindet.
- Ist `trusted_ip` privat und hat die Sitzung keinen vollständigen Tunnel, ein Netzwerk, das eine Adresse aus `hub_addresses` in `push.json` enthält: die Hauptadresse des Knotens und den Host, wenn er eine Adresse ist. Sonst würde die Route zum Server in den Tunnel führen und das VPN beendet werden. Bei einem vollständigen Tunnel behält der Client eine Host-Route zu seinem Server.
- Die /32 eines DC in `hub_addresses`, wenn `trusted_ip` privat ist: Der Benutzer ist im Büro, und der DC ist zugleich der Server. Das gilt auch bei einem vollständigen Tunnel: Die übertragene /32 ist gleich der Host-Route des Clients zu seinem Server und hat Vorrang. Der Benutzer erreicht den DC dann über das LAN. Samba akzeptiert nur eine private Adresse, so dass ein Benutzer im Internet sie nie als Serveradresse verwendet.

Der Hook liest den vollständigen Tunnel der Sitzung, nicht den des Hubs: Ein Konto ohne das Internetrecht hat keine Host-Route zu seinem Server.

Die Routen werden auch übertragen, während das LAN geschlossen ist: Eine Änderung der übertragenen Optionen lässt NetworkManager bei der nächsten erneuten Verbindung seine Routen verlieren.

#### Änderungen der Liste

Die Liste steht nicht in `server.env`: Eine Änderung schreibt `push.json` und `firewall.env` neu und lädt dann die Regeln neu, ohne Neustart. Ein entferntes Netzwerk ist geschlossen, bevor die Aktion endet. Eine neue Route kommt bei der nächsten Verbindung.

Bei ausgeschaltetem `lan_access` bleibt die Liste gespeichert, aber das Modul liest sie über eine einzige Funktion, die dann eine leere Liste liefert. `push.json` und `firewall.env` sind Byte für Byte die einer leeren Liste: keine Route, keine Regel, und kein Knoten kann das LAN geschlossen halten. Die Container und ihre Skripte kennen die Einstellung nicht.

#### Adressen der Knoten

Jede Instanz veröffentlicht `OVPN_NODE_ADDRS` in ihrer Umgebung: alle IPv4-Adressen ihrer Maschine. Auch ein Hub tut das: Er kann ein Knoten eines anderen Hubs gewesen sein, der ihn bis zum `remove-spoke` in seiner Liste führt. Können die Adressen nicht gelesen werden, bleibt der letzte Wert erhalten.

Eine Instanz veröffentlicht beim Start ihrer Units, bei jedem Speichern, bei `request-spoke-certificate`, nach einer Wiederherstellung, einem Klonen oder Verschieben, beim Update und wenn ein Hub `hub-changed` veröffentlicht. Ein Speichern des Hubs aktualisiert also alle seine Knoten.

Der Core kopiert die Umgebung erst nach Ende einer Aktion nach Redis, daher schreibt die Instanz den Schlüssel auch sofort in das Redis des Leaders und veröffentlicht dann `spoke-changed`. Sie tut nichts, wenn sich der Wert nicht geändert hat und der letzte Versuch hinausging. Die Verbindung zum Leader wird nach 2 Sekunden ohne neuen Versuch aufgegeben: Eine Unit startet auch dann, wenn der Leader ausgeschaltet ist. Ein fehlgeschlagener Versuch hinterlässt `node-addrs-pending` im Zustandsverzeichnis, und der nächste Start, das nächste Speichern oder Ereignis sendet den Wert erneut.

Solange ein Knoten des Hubs nichts veröffentlicht hat, hält der Hub das gesamte LAN geschlossen und nennt ihn in `lan_blocked_by`. Der Internetausgang und die Knoten bleiben offen. Ein Knoten, dessen Instanz den Cluster verlassen hat, zählt nicht. Während eines Verschiebens teilen sich Original und Kopie die uuid: Der Hub weist die Adressen beider ab. Eine Adresse, die einem Knoten später hinzugefügt wird, ist bis zu seiner nächsten Aktualisierung offen.

### Rechte jedes Kontos

Jedes Konto hat ein Internetrecht und ein LAN-Recht. Das Modul schreibt sie in `/run/ovpn/rights.json`, bei jedem Start und bei jeder Änderung eines Kontos: `{"alice": {"allow_internet": true, "allow_lan": false}}`. Jedes Konto ist aufgeführt, mit beiden Schlüsseln. `accounts.json` speichert nur `false`: Ein Konto ohne Schlüssel hat beide Rechte.

Die Tabelle `inet roadwarrior` enthält zwei Sets von VPN-Adressen, `internet_users` und `lan_users`. Die [Ausgangsregeln](#netzwerke-hinter-dem-hub) akzeptieren einen Benutzer, und die Antworten an diesen Benutzer, nur, wenn die Adresse im Set des Rechts steht. Die übertragenen Optionen sind Komfort, die Sets sind der Schutz: Ein Konto ohne das Internetrecht bringt mit `redirect-gateway` im Profil nichts nach draußen, und eines ohne das LAN-Recht erhält mit von Hand hinzugefügter Route keine Antwort aus dem LAN.

Die Sets folgen nur den Rechten, nicht den Einstellungen des Hubs: Ein später geöffnetes LAN funktioniert für die offenen Sitzungen. Die Verbindungsregeln und die DC-Regeln stehen vor dem Ausgang und lesen die Sets nicht.

Die Hooks:

- `client-connect`, `ovpn-connect`, läuft vor den übertragenen Optionen. In einer nft-Transaktion nimmt er die VPN-Adresse aus beiden Sets und fügt sie dann den Sets der Rechte hinzu, so dass eine Adresse nie ein Recht ihres letzten Benutzers behält. Nur ein eindeutiges `true` in `rights.json` erteilt ein Recht: Eine fehlende oder beschädigte Datei, ein nicht darin enthaltenes Konto oder ein anderer Wert erteilt keines und protokolliert eine Zeile. Schlägt nft fehl, erhält die Sitzung auch in den übertragenen Optionen kein Recht. Der Hook liest dann die Sets: Steht die Adresse noch in einem, oder können die Sets nicht gelesen werden, weist er die Anmeldung mit `error` ab. Sonst erreicht die Sitzung nur die Knoten.
- `client-disconnect`, `ovpn-disconnect`, nimmt die Adresse aus beiden Sets und zeichnet dann die Abmeldung auf. Er zeichnet sie auch auf, wenn nft fehlschlägt, und protokolliert den Fehler. Er läuft auch nach einer abgewiesenen Anmeldung.
- OpenVPN führt die Hooks ohne `PATH` aus: Sie rufen `/usr/sbin/nft` auf.

Bei einer zweiten Anmeldung desselben Kontos oder einem Soft-Restart des Clients führt OpenVPN den connect-Hook der neuen Sitzung erst aus, nachdem der disconnect-Hook der alten beendet ist. So entfernt die alte Sitzung nie die Adresse der neuen.

`ovpn-firewall start` leert die Sets, in der Transaktion der Basisregeln. Nur der Benutzerserver führt es aus, beim Start, bevor sein Tunnel existiert: Keine Sitzung ist offen, und ein Absturz des Servers hinterlässt Adressen, die kein disconnect-Hook entfernt hat. Ein einfaches `ovpn-firewall`, ausgeführt vom Verbindungsserver, bei einem Speichern oder einem Ereignis, behält die Sets und damit die Rechte der offenen Sitzungen.

`set-account-rights` schreibt die Dateien und führt dann `ovpn-mgmt enforce NAME` im Benutzerserver aus, das für jede offene Sitzung des Kontos die Sets mit `rights.json` vergleicht:

- Eine Adresse im Set eines Rechts, das das Konto verloren hat, verlässt zuerst dieses Set, dann wird jede Sitzung des Kontos geschlossen, wie bei `disable-account`. So schließt sich der Zugang sofort, selbst wenn der Client das Beenden ignoriert.
- `enforce` nimmt eine Adresse nur aus einem Set heraus, es fügt nie eine hinzu: Die Adresse kann bereits zu einem anderen Konto gehören. Ein erteiltes Recht bewirkt bis zur nächsten Anmeldung nichts.
- Können die Sets nicht gelesen werden, werden die Sitzungen geschlossen, wenn dem Konto ein Recht fehlt.
- Ein fehlgeschlagenes Entfernen oder Beenden lässt die Aktion fehlschlagen. Keine offene Sitzung ist kein Fehler, ebenso wenig ein Server, der auf seinem Management-Socket noch nicht antwortet: Dann ist keine Sitzung offen.

Nach einem fehlgeschlagenen Beenden ist die Adresse bereits aus den Sets entfernt, so dass ein einfaches `enforce` nichts zu tun fände. `set-account-rights` hält das Konto in `rights-kill-pending.json` im Zustandsverzeichnis fest, und der nächste Aufruf führt `ovpn-mgmt enforce NAME --retry` aus: Es schließt die Sitzungen, wenn dem Konto noch immer ein Recht fehlt. Ein Aufruf, der gelingt oder den Server gestoppt vorfindet, streicht das Konto aus der Liste. Ohne ausstehendes Beenden schließt ein Aufruf niemanden, wenn kein Set eine Adresse enthält, die es nicht enthalten sollte.

### Erneute Verbindung nach einem Ausfall

Ein Client behält sein tun-Gerät während einer erneuten Verbindung (`persist-tun`). Mit dem gesamten Verkehr im Tunnel würde eine neue DNS-Anfrage für den Host des Servers in den toten Tunnel gehen, und der Client käme nie zurück. Deshalb enthält das Profil bei eingeschaltetem `full_tunnel` auch `preresolve`: Der Client löst den Host auf, bevor er sich verbindet, und behält diese Adresse. Die Zeile steht im Einzelprofil und in beiden Profilen der Zip-Datei. Ein Profil, das bei ausgeschaltetem `full_tunnel` erstellt wurde, hat die Zeile nicht: Es muss neu heruntergeladen werden.

`preresolve` wird bei ausgeschaltetem `full_tunnel` weggelassen, so dass der Client einem Hub folgt, der eine neue Adresse erhält. Mit `preresolve` muss ein Client nach einem solchen Umzug von Hand neu gestartet werden.

NetworkManager ignoriert `preresolve`. Mit einem Hostnamen im Profil kann er nach einem langen Ausfall hängen bleiben: Schalten Sie das VPN aus und wieder ein.

### Stabile VPN-Adressen

Der Benutzerserver speichert die VPN-Adresse jedes Kontos in `/etc/openvpn/ipp.txt`, alle 30 Sekunden und wenn er stoppt, bei ein- oder ausgeschaltetem `full_tunnel`. Ein Konto erhält nach einem Neustart des Hubs dieselbe Adresse. NetworkManager verliert seine Tunnelrouten, wenn eine erneute Verbindung eine andere Adresse bringt, und sendet den Verkehr dann außerhalb des Tunnels.

Die Datei kann einer NetworkManager-Sitzung nicht helfen, die offen ist, während sich `full_tunnel` ändert: Die übertragenen Optionen ändern sich, und sie verliert ihre Routen auf die gleiche Weise, bis der Benutzer das VPN aus- und wieder einschaltet.

OpenVPN behandelt die Datei als Vorschlag:

- Eine Adresse, die in den letzten 30 Sekunden vor einem Absturz erstmals vergeben wurde, kann verloren gehen.
- Ein anderes Konto, das sich zuerst verbindet, nimmt eine freie Adresse, keine bekannte.
- Wenn alle Adressen bekannt sind, wird die zuerst freigegebene erneut vergeben. Verwenden Sie ein Netzwerk, das größer als die Anzahl der Konten ist.
- Ein entferntes Konto behält seine Zeile, bis die Adresse benötigt wird.
- Zeilen außerhalb eines neuen Netzwerks werden ignoriert.

Die Datei liegt im Volume des Servers und übersteht daher einen Neustart, ein Update, ein Backup, ein Klonen und ein Verschieben. Kein Recht und kein Filter darf sich auf sie stützen: Die Hooks erhalten die tatsächliche Adresse der Sitzung.

## Eine App den VPN-Clients vorbehalten

Der Hub führt kein NAT in Richtung der Knoten durch, und Traefik läuft im Netzwerk des Hosts, so dass es die echte VPN-Adresse des Clients sieht, zum Beispiel `10.8.0.2`. Eine HTTP-Route, bei der "Anfragen erlauben von" auf das VPN-Netzwerk gesetzt ist, nimmt dann nur die VPN-Clients an.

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

Damit dies funktioniert, muss der Client die App über das VPN erreichen. Das ist die Aufgabe des unten beschriebenen DNS.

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

Die Namen der HTTP-Routen und der FQDN des Hub-Knotens werden zur Adresse des Spoke des Knotens aufgelöst, der sie bereitstellt. Ihr Verkehr gelangt ins VPN, und Traefik sieht `10.8.0.x`. Ohne den VPN-Resolver liefert derselbe Name die öffentliche Adresse: Der Verkehr geht am Tunnel vorbei, und eine dem VPN vorbehaltene App antwortet mit 403.

Der Server überträgt den Resolver auf mehreren Wegen, damit jeder Client einen findet, den er kennt:

- `dhcp-option DNS 10.8.0.1`, für jeden Client;
- `dhcp-option DOMAIN <domain>`, damit NetworkManager und Windows diese Domänen an den VPN-Resolver senden;
- `dns server 0 address` und `resolve-domains`, das Split-DNS der Clients mit OpenVPN 2.6. `resolve-domains` wird bei eingeschaltetem `full_tunnel` weggelassen, so dass diese Clients jeden Namen an den VPN-Resolver senden;
- `dns search-domains`: Ein Client mit OpenVPN 2.7 verwirft die Zeilen `dhcp-option DOMAIN`, wenn er `dns`-Optionen erhält, und baut sie für NetworkManager aus dieser Liste neu auf.

OpenVPN verwirft eine Optionszeile mit mehr als 256 Zeichen. Deshalb werden `resolve-domains` und `search-domains` auf mehrere Zeilen verteilt. Der Client fügt sie zusammen.

Die Domänen sind die übergeordneten Domänen der Routennamen und des FQDN des Knotens, dazu der Samba-Realm, wenn der Dateiserver geöffnet ist. Teilt sich der VPN-Host eine dieser Domänen, werden anstelle der Domäne die vollständigen Hostnamen übertragen.

Der Host des VPN-Servers wird absichtlich ausgelassen. Ein Client, der den VPN-Resolver während einer erneuten Verbindung behält, würde sonst den Server im Tunnel suchen. Das gilt nicht, wenn `full_tunnel` eingeschaltet ist: Dann fragt der Client jeden Namen über das VPN ab, den Server eingeschlossen.

Wird eine HTTP-Route hinzugefügt oder entfernt, schreibt das Ereignis `hosts-changed` die dnsmasq-Liste neu. Der Hook `client-connect` des Servers überträgt die Routen und die Domänen, die bei jeder Sitzung neu gelesen werden: Eine neue Domäne erreicht einen Client bei seiner nächsten Verbindung, ohne Neustart des Servers.

## Windows-Clients in der Domäne

Siehe [Windows-Computer in der Domäne](admin-guide.md#windows-computer-in-der-domäne) im Administratorhandbuch.

## Das VPN verwenden

Das Profil enthält keine DNS-Einstellung: Der Server überträgt sie bei jeder Verbindung. NetworkManager, OpenVPN Connect, OpenVPN GUI unter Windows und Tunnelblick wenden sie von selbst an. Der Befehl `openvpn` unter Linux benötigt ein Hilfsprogramm, siehe das [Benutzerhandbuch](user-guide.md#linux-mit-dem-befehl-openvpn).

Das Benutzerhandbuch erklärt auch, wie Sie [den Namen einer App prüfen](user-guide.md#die-verbindung-prüfen). Um weiterzugehen, vom verbundenen Client aus, wobei der Hub-Knoten auf `10.8.1.2` liegt:

1. Die Pakete gehen durch den Tunnel.

       ip route get 10.8.1.2                 # Linux: dev tun0
       route print                           # Windows: 10.8.1.0 on the VPN adapter

2. Traefik sieht die VPN-Adresse. Eine App, bei der "Anfragen erlauben von" auf das VPN-Netzwerk gesetzt ist, öffnet sich mit dem VPN und antwortet ohne das VPN mit 403.

## Ein Hub und seine Knoten

Der Hub ist die Instanz, mit der sich die Benutzer verbinden, mit einem Profil. Jeder andere Knoten, der Apps bereitstellt, führt eine Instanz mit der Rolle "Knoten eines Hubs" aus, einen Spoke. Der Spoke hat keine Benutzer und keinen öffentlichen Port: Er tritt dem Hub über das Cluster-VPN bei. Die Benutzer des Hubs erreichen dann die Apps und den Samba-DC jedes Spoke.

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

Der Core leitet nie zwischen zwei Zonen eines Knotens weiter. Daher betreibt der Hub seine zwei Tunnel in einem privaten Netzwerk-Namespace, der dem Modul gehört, und leitet dort mit seinen eigenen nft-Regeln weiter. Die Firewall des Knotens ist nicht beteiligt. Die Regeln lassen einen Benutzer eine Verbindung zu einem Knoten öffnen und sonst nichts, außer wenn `full_tunnel` oder `lan_access` eingeschaltet ist: Benutzer erreichen einander nie, und ein Knoten öffnet nie eine Verbindung zu einem Benutzer.

Der Hub führt kein NAT in Richtung der Knoten durch. Jeder Knoten sieht die echte VPN-Adresse des Clients, zum Beispiel `10.8.0.5`, und eine HTTP-Route jedes Knotens filtert, wenn "Anfragen erlauben von" auf das VPN-Netzwerk gesetzt ist. Das tun-Gerät des Spoke nimmt das Präfix beider Netzwerke an, hier `/23`, so dass die Antworten ohne zusätzliche Route in den Tunnel zurückgehen.

Der Hub betreibt auch einen Spoke für seinen eigenen Knoten: Aus dem privaten Namespace werden die Apps des Knotens wie die der anderen erreicht.

### Adressen

Die Verbindung belegt das Netzwerk neben dem VPN-Netzwerk, im selben Supernetz. Mit `10.8.0.0/24`:

| Adresse | Aufgabe |
|---|---|
| `10.8.0.1` | Benutzerserver und Resolver des Hubs |
| `10.8.0.2` und höher | Benutzer |
| `10.8.1.1` | Verbindungsserver des Hubs |
| `10.8.1.2` | Spoke des Hub-Knotens |
| `10.8.1.3` und höher | Spokes der anderen Knoten, in der Reihenfolge ihres Beitritts |

Die Validierung des Hubs weist ein VPN-Netzwerk ab, dessen Supernetz sich mit einem Netzwerk eines Knotens oder dem Cluster-VPN überschneidet. Sie weist auch ein Netzwerk ab, dessen Nachbar öffentlich ist: Der Nachbar von `192.168.0.0/16` ist `192.169.0.0/16`.

### DNS

Der Resolver des Hubs beantwortet jeden App-Namen mit der Adresse des Spoke des Knotens, der die App bereitstellt. Wenn ein Spoke seinen Samba-DC öffnet, wird der Realm an den DC weitergeleitet, und der Hub überträgt eine Route zur DC-Adresse über diesen Knoten.

Die Namen stammen aus den tatsächlichen Routen jedes Traefik, gelesen mit `list-routes`. Das Hosts-Set von Traefik behält den Namen einer Route, die auf einen anderen Knoten verschoben wurde, so dass es die Benutzer zu einem Knoten ohne diese Route schicken würde. Hat ein Name eine Route auf zwei Knoten, gewinnt der Knoten des Hubs: Es handelt sich um eine Fehlkonfiguration oder ein laufendes Klonen, daher warnt der Hub nicht davor.

Der Hub löst die Namen bei drei Ereignissen erneut auf. `hosts-changed` kommt von Traefik, wenn sich dessen Hosts-Set ändert. `module-removed` schließt ein Verschieben, ein Klonen oder eine Wiederherstellung mit Ersetzen ab, die das Hosts-Set unverändert lassen: Die Routen des entfernten Moduls werden ausgelassen, da Traefik sie möglicherweise noch einen Moment lang aufführt. `spoke-changed` kommt von einem Knoten des Hubs, wenn seine Einstellungen gespeichert werden oder sich seine Adressen ändern: Der Hub liest erneut in der Umgebung des Knotens, ob dieser seinen Samba-DC freigibt, die einzige Stelle, an der dies gesetzt ist, und überträgt oder entfernt die Route zum DC. Der Core kopiert die Umgebung erst nach Ende einer Aktion nach Redis. Deshalb schreibt der Knoten `OVPN_EXPOSE_SAMBA` und `OVPN_EXPOSE_SSH` in das Redis des Leaders, bevor er veröffentlicht, und der Hub liest seine eigenen Werte aus seiner Umgebung. Ein Speichern genügt. Er liest auch die Adressen des Knotens, siehe [Adressen der Knoten](#adressen-der-knoten). `module-added` ist hier nutzlos, das neue Modul hat noch keine Route.

### Beitreten

Keine Instanz hat Rechte an einer anderen. Ein Knoten schreibt nur seine eigenen Schlüssel in Redis: seine Umgebung und `spoke-changed` auf seinem eigenen Ereigniskanal. Ein Hub veröffentlicht `hub-changed` auf seinem eigenen Kanal. Eine Berechtigung wie `roadwarrior@any` trifft auch auf die Instanz selbst zu und ersetzt ihre Rolle `selfadm`: Wiederherstellung und Klonen könnten `configure-module` nicht mehr aufrufen. Der Administrator oder die Oberfläche des Knotens übermittelt die Anfrage:

1. `request-spoke-certificate` auf dem Knoten erzeugt einmalig seinen Schlüssel und gibt eine Zertifikatsanforderung zurück. Der Schlüssel verlässt den Knoten nie.
2. `add-spoke` auf dem Hub signiert sie mit der CA der Verbindung, die von der CA der Benutzer getrennt ist, und gibt die Adresse des Knotens zurück.
3. `configure-module` auf dem Knoten nimmt diese Antwort als `join` entgegen.

Der Knoten bewahrt die Antwort in seinem Backup auf, so dass eine Wiederherstellung oder ein erneutes Speichern keinen neuen Beitritt benötigt. Der Hub und seine Knoten kennen einander über die uuid des Moduls: Eine Wiederherstellung an Ort und Stelle ändert die Modul-ID, nie die uuid. Ein Spoke folgt seinem Hub, wenn dieser umzieht: Sein Client beendet sich, wenn der Hub nicht mehr antwortet, und liest beim nächsten Start die Cluster-VPN-Adresse und den Port des Hubs. Ein auf eine neue uuid geklonter Hub benötigt einen erneuten Beitritt der Knoten. Ein auf eine neue uuid geklonter Knoten verwirft den kopierten Beitritt, damit er nicht die Verbindung seines Originals übernimmt: Lassen Sie ihn über seine Einstellungen erneut beitreten. Ein Knoten, der vor seinem Hub wiederhergestellt wird, bleibt gestoppt. Ein Hub veröffentlicht bei jedem Speichern `hub-changed`, und der Knoten startet dann.

`remove-spoke` auf dem Hub widerruft das Zertifikat eines Knotens und beendet seine Verbindung über den Management-Socket des Verbindungsservers. Der Verbindungsserver liest die neue Sperrliste bei der nächsten Verbindung. Der Knoten versucht es weiter, bis sich seine Rolle ändert.

### Aktionen an Knoten halten die Benutzer verbunden

Der Administrator arbeitet oft über das VPN. Deshalb starten `add-spoke`, `remove-spoke` und die Ereignisse den Benutzerserver nie neu: Die neuen Routen und Domänen gelten bei der nächsten Sitzung jedes Clients. Nur der Verbindungsserver startet neu, wenn sich die Route zu einem Samba-DC ändert. Der Benutzerserver startet nur neu, wenn `configure-module` seine eigenen Einstellungen ändert. Ein Speichern des Hubs behält das Zertifikat des Spoke seines Knotens, solange es gültig ist, so dass die Verbindung dieses Knotens bestehen bleibt.

### Durchsatz

Ein Paket durchläuft drei OpenVPN-Prozesse, den Benutzerserver, den Verbindungsserver und den Spoke, sowie zwei pasta-Übersetzungen. Auf Test-VMs erreichte ein Client etwa 300 Mbit/s zu einem anderen Knoten, über HTTP, HTTPS und SMB, gegenüber etwa 880 Mbit/s bei einem OpenVPN-Server im Netzwerk des Hosts. Die Apps des Hub-Knotens nehmen denselben Weg. Kernel-DCO würde diese Kosten senken, aber ein rootless Modul kann keinen DCO-Peer hinzufügen.

## Klonen und Verschieben

Ein Klonen oder Verschieben kopiert die PKI, die Konten, die Authenticator-Geheimnisse und den Verlauf. Die neue Instanz erzeugt ihr eigenes tun-Gerät und ihre eigene Zone auf dem Zielknoten, und ein Hub seinen öffentlichen Port. Die Profile behalten den alten Host. Sie funktionieren wieder, sobald der Hostname auf den neuen Knoten zeigt. Ist der Host eine IP-Adresse, die nicht zum neuen Knoten führt, müssen die Konten entfernt und neu angelegt werden, weil der Host gesperrt ist, solange Konten vorhanden sind. Solange die ursprüngliche Instanz noch auf demselben Knoten läuft, kann die Kopie nicht denselben Port und dasselbe Netzwerk belegen, und sie bleibt gestoppt, bis das Original entfernt wird.
