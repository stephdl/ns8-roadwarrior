# ns8-roadwarrior

[English](README.md) · [Français](README.fr.md) · [Español](README.es.md) · **Italiano** · [Deutsch](README.de.md)

Server OpenVPN road warrior per [NethServer 8](https://github.com/NethServer/ns8-core).
Gli utenti remoti raggiungono il cluster da qualsiasi luogo: le app web di ogni nodo tramite
Traefik e, quando un nodo lo consente, le sue condivisioni Samba e il suo SSH. Un'app web può
restare chiusa a Internet e aperta solo agli utenti della VPN.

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

Gli utenti si connettono a un solo nodo, l'hub. Gli altri nodi si uniscono all'hub e si
raggiungono allo stesso modo. Per impostazione predefinita solo il cluster passa nel tunnel:
Internet e la rete di casa dell'utente restano fuori. Con `full_tunnel` attivo, anche il
traffico Internet degli utenti passa dall'hub ed esce con l'indirizzo del nodo hub. Con
`lan_access` attivo, gli utenti raggiungono anche le reti di `lan_networks` dietro il nodo hub,
come una stampante o un NAS.

Ogni account riceve un certificato in un profilo `.ovpn`. In modalità password l'utente digita
anche la password del dominio utente, e un codice di un'app di autenticazione quando l'account
ne ha una. Un account può avere una data di fine: da quel momento viene rifiutato e la sua
sessione aperta si chiude. Ogni account può essere tenuto fuori da Internet o dalla rete locale
dell'hub, e raggiunge comunque le app.

## Documentazione

- [Guida per l'amministratore](docs/it/admin-guide.md): per l'amministratore NS8. Installazione,
  hub e nodi, impostazioni, account, autenticatore, DNS, cluster-admin, backup, risoluzione dei
  problemi.
- [Guida utente](docs/it/user-guide.md): per gli utenti della VPN. Installare il client su Windows,
  Linux, macOS o su un telefono, importare il file `.ovpn`, connettersi, verificare.
- [Come funziona la rete](docs/it/network.md): il percorso di un pacchetto, l'accesso, dove possono
  andare i pacchetti, il DNS, l'hub e i suoi nodi.

## Avvio rapido

Il modulo richiede NethServer 8 core 3.26.0 o successivo, su Rocky Linux 9 o Debian 13.

```sh
add-module ghcr.io/stephdl/roadwarrior:latest 1
```

L'output del comando restituisce il nome dell'istanza, per esempio `roadwarrior1`. Compilare poi
la pagina Impostazioni, oppure:

```sh
api-cli run module/roadwarrior1/configure-module --data '{"host": "vpn.example.org", "port": 1194, "network": "10.8.0.0/24", "auth_mode": "certificate"}'
```

Aprire la porta UDP sul router, verso il nodo. Creare un account nella pagina Account, scaricarne
il profilo e consegnarlo all'utente insieme alla [guida utente](docs/it/user-guide.md).

## Limiti noti

- Un'istanza per nodo. I suoi utenti si connettono a un solo hub per VPN.
- La VPN raggiunge solo i nodi. Per Internet serve `full_tunnel` attivo, e per la LAN del nodo
  hub `lan_access` attivo con una rete in `lan_networks`. La LAN dietro un altro nodo non viene
  mai raggiunta.
- I dispositivi della LAN vedono l'indirizzo del nodo hub, non quello dell'utente. Un nodo del
  cluster che non è un nodo di questo hub viene raggiunto come qualsiasi computer della LAN, SSH
  compreso.
- Una sessione di NetworkManager aperta mentre cambia `lan_access` o `lan_networks` perde le
  rotte del tunnel alla riconnessione successiva: l'utente spegne e riaccende la VPN.
- Solo IPv4. Con `full_tunnel` attivo, i client rifiutano IPv6, che quindi non esce fuori dal
  tunnel.
- Con `full_tunnel` attivo, gli utenti hanno bisogno di un nuovo profilo per ritornare da soli
  dopo una lunga interruzione. Windows, macOS e i telefoni non sono stati provati con questa
  opzione, NetworkManager solo in un container.
- Una sessione di NetworkManager aperta mentre cambia `full_tunnel` perde le rotte del tunnel:
  l'utente spegne e riaccende la VPN.
- `host`, `port`, `network` e `auth_mode` non possono cambiare finché esistono account.
- L'autenticatore viene configurato dall'amministratore, insieme all'utente, dalla pagina
  Account.
- In modalità certificato il solo profilo dà accesso. Inviarlo tramite un canale sicuro.

## Test

I test unitari in [tests/unit/](tests/unit/) verificano la logica del modulo in pochi secondi.
Richiedono solo podman, e la CI li esegue prima di ogni build delle immagini:

```sh
tests/unit/run.sh
```

`tests/unit/run.sh ui` esegue solo i test del codice del browser, `server` quelli degli script
del server, e `shell` esegue shellcheck.

I test Robot Framework in [tests/](tests/) installano il modulo, poi connettono dal nodo dei veri
client OpenVPN: modalità certificato, modalità password con un autenticatore, backup e
ripristino. Una suite dell'interfaccia cattura delle schermate. L'ultima suite rimuove il modulo.

La CI li esegue in una macchina virtuale QEMU con il workflow condiviso di
[ns8-github-actions](https://github.com/NethServer/ns8-github-actions), dopo ogni build delle
immagini.

## Traduzioni

L'interfaccia è tradotta in inglese, francese, italiano, tedesco, spagnolo, portoghese,
portoghese brasiliano e basco, in `ui/public/i18n/<lang>/translation.json`. Questo README e le
pagine di `docs/` sono tradotti in francese, spagnolo, italiano e tedesco, in `README.<lang>.md`
e `docs/<lang>/`.
