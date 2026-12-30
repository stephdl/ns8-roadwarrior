# ns8-roadwarrior

[English](README.md) · [Français](README.fr.md) · [Español](README.es.md) · [Italiano](README.it.md) · **Deutsch**

OpenVPN-Road-Warrior-Server für [NethServer 8](https://github.com/NethServer/ns8-core).
Entfernte Benutzer erreichen den Cluster von überall: die Web-Apps jedes Knotens über Traefik
und, wenn ein Knoten es erlaubt, seine Samba-Freigaben und sein SSH. Eine Web-App kann für das
Internet geschlossen bleiben und nur den VPN-Benutzern offenstehen.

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

Die Benutzer verbinden sich mit einem Knoten, dem Hub. Die anderen Knoten treten dem Hub bei
und werden auf die gleiche Weise erreicht. Standardmäßig geht nur der Verkehr zum Cluster durch
den Tunnel: Das Internet und das Heimnetz des Benutzers bleiben außerhalb. Ist `full_tunnel`
eingeschaltet, geht auch der Internetverkehr der Benutzer über den Hub und verlässt ihn mit der
Adresse des Hub-Knotens. Ist `lan_access` eingeschaltet, erreichen die Benutzer auch die
Netzwerke aus `lan_networks` hinter dem Hub-Knoten, zum Beispiel einen Drucker oder ein NAS.

Jedes Konto erhält ein Zertifikat in einem `.ovpn`-Profil. Im Passwortmodus gibt der Benutzer
außerdem das Passwort der Benutzerdomäne ein sowie einen Code aus einer Authenticator-App,
wenn das Konto einen Authenticator hat. Ein Konto kann ein Enddatum haben: Ab diesem Zeitpunkt
wird es abgewiesen, und seine offene Sitzung wird geschlossen. Jedes Konto kann vom Internet
oder vom lokalen Netzwerk des Hubs ferngehalten werden und erreicht dennoch die Apps.

## Dokumentation

- [Administratorhandbuch](docs/de/admin-guide.md): für den NS8-Administrator. Installation, Hub
  und Knoten, Einstellungen, Konten, Authenticator, DNS, cluster-admin, Backup,
  Fehlerbehebung.
- [Benutzerhandbuch](docs/de/user-guide.md): für die VPN-Benutzer. Den Client unter Windows,
  Linux, macOS oder auf einem Telefon installieren, die `.ovpn`-Datei importieren, verbinden,
  prüfen.
- [So funktioniert das Netzwerk](docs/de/network.md): der Weg eines Pakets, die Anmeldung, wohin
  die Pakete gehen können, das DNS, der Hub und seine Knoten.

## Schnellstart

Das Modul benötigt NethServer 8 Core 3.26.0 oder neuer, unter Rocky Linux 9 oder Debian 13.

```sh
add-module ghcr.io/stephdl/roadwarrior:latest 1
```

Die Ausgabe des Befehls liefert den Namen der Instanz, zum Beispiel `roadwarrior1`. Füllen Sie
dann die Seite Einstellungen aus, oder:

```sh
api-cli run module/roadwarrior1/configure-module --data '{"host": "vpn.example.org", "port": 1194, "network": "10.8.0.0/24", "auth_mode": "certificate"}'
```

Leiten Sie den UDP-Port auf Ihrem Router an den Knoten weiter. Erstellen Sie auf der Seite
Konten ein Konto, laden Sie sein Profil herunter und geben Sie es dem Benutzer zusammen mit dem
[Benutzerhandbuch](docs/de/user-guide.md).

## Bekannte Einschränkungen

- Eine Instanz pro Knoten. Ihre Benutzer verbinden sich mit einem Hub pro VPN.
- Das VPN erreicht nur die Knoten. Für das Internet muss `full_tunnel` eingeschaltet sein, für
  das LAN des Hub-Knotens `lan_access` mit einem Netzwerk in `lan_networks`. Das LAN hinter
  einem anderen Knoten wird nie erreicht.
- Die Geräte im LAN sehen die Adresse des Hub-Knotens, nicht die des Benutzers. Ein
  Cluster-Knoten, der kein Knoten dieses Hubs ist, wird wie jeder Computer des LAN erreicht,
  SSH eingeschlossen.
- Eine NetworkManager-Sitzung, die offen ist, während sich `lan_access` oder `lan_networks`
  ändert, verliert bei der nächsten erneuten Verbindung ihre Tunnelrouten: Der Benutzer
  schaltet das VPN aus und wieder ein.
- Nur IPv4. Ist `full_tunnel` eingeschaltet, weisen die Clients IPv6 ab, so dass es das Gerät nicht
  außerhalb des Tunnels verlässt.
- Ist `full_tunnel` eingeschaltet, benötigen die Benutzer ein neues Profil, um nach einem
  langen Ausfall von selbst zurückzukommen. Windows, macOS und Telefone sind damit nicht
  getestet, NetworkManager nur in einem Container.
- Eine NetworkManager-Sitzung, die offen ist, während sich `full_tunnel` ändert, verliert ihre
  Tunnelrouten: Der Benutzer schaltet das VPN aus und wieder ein.
- `host`, `port`, `network` und `auth_mode` können nicht geändert werden, solange Konten
  vorhanden sind.
- Der Authenticator wird vom Administrator zusammen mit dem Benutzer auf der Seite Konten
  eingerichtet.
- Im Zertifikatsmodus gewährt das Profil allein den Zugriff. Senden Sie es über einen sicheren
  Kanal.

## Tests

Die Unit-Tests in [tests/unit/](tests/unit/) prüfen die Logik des Moduls in wenigen Sekunden.
Sie benötigen nur podman, und die CI führt sie vor jedem Image-Build aus:

```sh
tests/unit/run.sh
```

`tests/unit/run.sh ui` führt nur die Tests des Browser-Codes aus, `server` die der
Server-Skripte, und `shell` führt shellcheck aus.

Die Robot-Framework-Tests in [tests/](tests/) installieren das Modul und verbinden dann echte
OpenVPN-Clients vom Knoten aus: Zertifikatsmodus, Passwortmodus mit einem Authenticator, Backup
und Wiederherstellung. Eine UI-Suite erstellt Screenshots. Die letzte Suite entfernt das Modul.

Die CI führt sie nach jedem Image-Build in einer virtuellen QEMU-Maschine mit dem gemeinsamen
Workflow von [ns8-github-actions](https://github.com/NethServer/ns8-github-actions) aus.

## Übersetzungen

Die Oberfläche ist in Englisch, Französisch, Italienisch, Deutsch, Spanisch, Portugiesisch,
brasilianischem Portugiesisch und Baskisch übersetzt, in `ui/public/i18n/<lang>/translation.json`.
Diese README und die Seiten in `docs/` sind in Französisch, Spanisch, Italienisch und Deutsch
übersetzt, in `README.<lang>.md` und `docs/<lang>/`.
