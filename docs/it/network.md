# Come funziona la rete

[English](../network.md) · [Français](../fr/network.md) · [Español](../es/network.md) · **Italiano** · [Deutsch](../de/network.md)

Questa pagina spiega il percorso di un client VPN, da Internet alle app web del nodo, e agli altri nodi del cluster.

Un'istanza è un hub, l'impostazione predefinita, oppure un nodo di un hub, uno spoke. Un hub senza nodi serve le app del proprio nodo. Vedere [Un hub e i suoi nodi](#un-hub-e-i-suoi-nodi) per gli altri nodi.

## Gli elementi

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

Il modulo è rootless, quindi non può creare dispositivi di rete o regole firewall sul nodo. Lo chiede invece al core:

- `add_tun` crea il dispositivo tun dello spoke con il suo indirizzo sul collegamento, per esempio `10.8.1.2/23`.
- `add_custom_zone` mette il tun in una propria zona firewalld. Quella zona apre solo le porte di cui i client hanno bisogno.
- `add_public_service` apre la porta UDP dell'istanza sul lato pubblico.

Il server utenti, il server di collegamento e il resolver sono eseguiti in un namespace di rete privato, di proprietà del modulo. Lì creano i propri dispositivi tun e inoltrano il traffico tra essi. Lo spoke è eseguito con la rete dell'host e riceve il suo tun dal core. Non configura da sé indirizzi o rotte (`ifconfig-noexec`, `route-noexec`).

## Un accesso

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

In modalità certificato i passaggi della password e del codice vengono saltati: il solo certificato dà accesso.

Lo stato della richiesta del codice dura 3 minuti e vale una sola volta.

`ovpn-connect` viene eseguito a ogni nuova sessione, in entrambe le modalità. Per un account con una data di fine scrive `session-timeout` nelle opzioni della sessione sul server: i secondi rimanenti, al massimo 2147483647. Il server chiude la sessione alla scadenza. Un valore pari o inferiore a 0, o superiore a quel limite, aprirebbe la sessione senza limite, quindi un account senza tempo residuo viene invece rifiutato.

`session-timeout` non viene inviato al client. Il numero cambia a ogni accesso, e un client che riceve opzioni modificate chiude e riapre il suo tun quando si riconnette: NetworkManager allora perde le sue rotte. Il client viene quindi a sapere della fine solo quando il suo ping scade, circa un minuto dopo. Riprova e viene rifiutato.

Anche il token di sessione viene verificato rispetto alla data di fine: una riconnessione o una rinegoziazione dopo la fine viene rifiutata, con `account_expired` nella cronologia degli accessi.

Le date di fine si trovano in `/run/ovpn/expiry.json`. Un file mancante significa nessuna data. Un file che il server non riesce a leggere, o un valore che non è un numero intero per questo account, fa rifiutare l'accesso con `error`: un guasto non deve far entrare senza limite un account scaduto. Gli altri account non sono toccati da un valore errato.

### Lo scambio di chiavi

Il tunnel dell'utente usa il miglior scambio di chiavi che entrambe le parti conoscono. Con un client recente è `X25519MLKEM768`. Un client più vecchio usa `X25519`, oppure TLS 1.2. Con **Richiedi lo scambio di chiavi post-quantistico** attivo, il server utenti riceve `tls-groups X25519MLKEM768`. Un client che non lo supporta fallisce l'handshake: `no suitable key share` per X25519, `no shared cipher` per TLS 1.2. Con l'interruttore disattivato, la riga non c'è e il file è lo stesso di prima che l'opzione esistesse. Il collegamento tra i nodi ha sempre questa riga, quindi non dipende dall'interruttore.

## Dove possono andare i pacchetti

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

Il nodo non inoltra i pacchetti provenienti dalla zona tun. Un client raggiunge quindi i servizi dei nodi che si sono uniti all'hub, e nient'altro, a meno che `full_tunnel` sia attivo o `lan_access` sia attivo con una rete in `lan_networks`. La rotta predefinita del client resta sulla sua rete: il suo traffico Internet non entra nella VPN, a meno che `full_tunnel` sia attivo.

La zona del nodo non inoltra mai, e un modulo rootless non può aggiungere una policy firewalld. Internet e la LAN vengono quindi raggiunti dal pod hub: esso maschera gli utenti dietro l'indirizzo del nodo hub, senza firewalld. Per Internet serve `full_tunnel` attivo, per la LAN `lan_access` attivo con una rete in `lan_networks`.

L'uscita rifiuta gli indirizzi del nodo hub, letti a ogni avvio, a ogni salvataggio e a ogni evento: un indirizzo aggiunto in seguito viene rifiutato solo da quel momento, e un salvataggio delle impostazioni lo applica subito. Il gateway e i vicini del nodo vengono rifiutati solo quando si trovano su una rete privata.

L'SSH di un nodo è rifiutato dalla VPN per impostazione predefinita. Un Samba DC condiviso riceve una rotta verso il suo indirizzo, che spesso è l'indirizzo LAN del nodo. L'SSH verso quell'indirizzo entra allora nella VPN e fallisce, mentre l'SSH verso l'indirizzo pubblico continua a funzionare. "Apri SSH alla VPN", impostato su ogni nodo, accetta SSH dagli utenti della VPN. Non apre SSH sull'indirizzo di un DC tenuto dal pod hub, vedere [Un Samba DC su un indirizzo del nodo hub](#un-samba-dc-su-un-indirizzo-del-nodo-hub). Il modulo trova la porta di sshd tra le porte aperte dal firewall del nodo: conserva quelle che rispondono con un saluto SSH, 22/tcp se nessuna lo fa. Una porta spostata in seguito viene applicata al salvataggio successivo delle impostazioni.

### Un Samba DC su un indirizzo del nodo hub

Il pod hub è eseguito con pasta. pasta copia nel pod ogni indirizzo della scheda principale del nodo. Un DC su uno di questi indirizzi, quello principale o un secondo, è allora locale al pod: il pod considera il suo traffico come proprio e non lo passa mai al nodo. Un DC su un'altra scheda, o su un altro nodo, non è nel pod e usa la sua rotta sul collegamento come prima. Il suo indirizzo apre allora ciò che apre la zona del nodo: le porte Samba, 80 e 443 con cluster-admin, 53, e SSH con "Apri SSH alla VPN". 9090 e 9100 restano chiuse.

`ovpn-firewall` trova questi DC: gli indirizzi di `S2S_ROUTES` che `ip -4 addr` mostra nel pod. Per ciascuno aggiunge regole ip, così l'utente raggiunge il DC attraverso il collegamento:

| Pref | Regola | Ruolo |
| --- | --- | --- |
| 50 | verso il DC, da `tunrw`: tabella `main`, solo una rotta /32 | l'utente va sul collegamento |
| 51 | la stessa da `lo` | il resolver del pod, e il controllo dell'origine delle risposte |
| 52 | verso il DC, da `tunrw`: unreachable | nessuna rotta sul collegamento, nessuna uscita |
| 100 | tabella `local`, spostata da pref 0 | le regole precedenti devono venire prima |

Senza un DC di questo tipo, il pod mantiene le regole predefinite 0, 32766 e 32767.

La catena forward filtra questo DC prima della regola che accetta il collegamento. Verso il collegamento accetta le porte Samba e il ping. Rifiuta il resto: SSH, cluster-admin su 80 e 443, 9090, 9100. L'elenco proviene da `FW_DC_TCP_PORTS` e `FW_DC_UDP_PORTS` in `firewall.env`, le porte Samba del modulo. Il DC vede l'indirizzo VPN dell'utente. Le regole del DC vengono prima della catena `exit`, così `node_addrs` non intercetta mai il DC, e il masquerade salta il collegamento.

Ogni passaggio lascia il DC chiuso, mai aperto. Le regole si aprono nell'ordine: filtro, 52, 100, rimozione di 0, 51, 50. Si chiudono nell'ordine 50, 51, 52, poi pref 0 ritorna prima che 100 venga tolta. Una regola già corretta non viene mai rimossa: le connessioni aperte restano. Se le regole di base falliscono, nessuna regola ip cambia. Se un comando `ip` fallisce, lo script registra una riga nel log e termina con 0: la VPN si avvia senza questo DC. Il server utenti e il server di collegamento eseguono lo script contemporaneamente all'avvio del pod: un lock in `/etc/openvpn/run` li fa attendere a vicenda.

Le regole seguono il DC a ogni avvio, salvataggio ed evento. Un nuovo `tunrw` le riceve di nuovo. Mentre il server di collegamento è fermo, il DC è irraggiungibile.

### Tutto il traffico attraverso l'hub

Con `full_tunnel` attivo, l'hook `client-connect` invia queste righe a ogni sessione di un account con il diritto Internet:

```
redirect-gateway def1 ipv6
ifconfig-ipv6 fdc8:5e1b:7d30::2/64 fdc8:5e1b:7d30::1
block-ipv6
```

L'hub instrada solo IPv4. Queste righe mandano nel tunnel anche il traffico IPv6 del client, dove il client lo scarta. Senza di esse, IPv6 uscirebbe fuori dalla VPN. L'indirizzo IPv6 è lo stesso indirizzo privato per ogni client: nulla viene mai instradato verso di esso, serve solo a reggere le rotte. Il server non ha un pool IPv6. Un nome con un indirizzo sia IPv4 sia IPv6 si apre via IPv4: la rotta IPv6 passa nel tunnel, quindi l'origine sarebbe l'indirizzo privato del tunnel, e il resolver di sistema mette IPv4 per primo.

Che cosa succede a un pacchetto IPv6:

- OpenVPN da 2.5 a 2.7: entra nel tunnel e il client lo scarta subito.
- OpenVPN 2.4 non conosce `block-ipv6`: il pacchetto raggiunge l'hub, che lo scarta. Il client attende, non ci sono fughe.
- Un client con IPv6 disattivato su Linux rifiuta la sessione: `Linux can't add IPv6 to interface tun0`. L'hub non può rilevarlo. L'utente aggiunge `--pull-filter ignore ifconfig-ipv6`, e lo rimuove se IPv6 viene riattivato: senza l'indirizzo del tunnel, il client non imposta alcuna rotta IPv6 e IPv6 esce fuori dal tunnel.
- NetworkManager: anche qui viene scartato, e si connette con IPv6 disattivato. Provato in un container, non su un vero desktop.

Un client Windows riceve anche `block-outside-dns`, così Windows non può interrogare gli altri resolver. L'hook legge la piattaforma inviata dal client, `IV_PLAT`. Solo `win` riceve l'opzione: gli altri sistemi registrano un errore di opzione. Un client che non invia alcuna piattaforma non la riceve, e l'hook registra una riga con il nome dell'account. Quel client potrebbe avere fughe DNS.

Con `full_tunnel` disattivato, le righe inviate sono le stesse di prima che questa opzione esistesse.

`get-configuration` restituisce `exit_state`:

- `off`: `full_tunnel` è disattivato, o l'istanza è un nodo di un hub.
- `open`: le regole di uscita sono caricate.
- `closed`: l'hub non ha potuto caricare le regole di uscita. Gli utenti raggiungono i nodi, non Internet.
- `unknown`: il server è arrestato, o le sue regole non sono ancora caricate.

Legge `ovpn-firewall status` nel server utenti, che non modifica alcuna regola. Stampa una riga JSON, come `{"exit": "open", "lan": "closed"}`. `exit` è `open` quando è caricata la regola con il contatore `exit_accepted`, `lan` quando lo è la regola con `lan_accepted`. Entrambi sono `unknown` quando le regole non possono essere lette.

### Reti dietro l'hub

La catena forward del pod hub accetta per primo il traffico del collegamento, come prima. Un DC su un indirizzo del nodo hub viene filtrato subito prima, vedere [Un Samba DC su un indirizzo del nodo hub](#un-samba-dc-su-un-indirizzo-del-nodo-hub). Poi salta alla catena `exit`, in quest'ordine:

1. risposte verso gli utenti: scarta quelle da `node_addrs` e dalla VPN del cluster, accetta quelle da una rete elencata verso un indirizzo di `lan_users`, e con `full_tunnel` attivo quelle da qualsiasi indirizzo esterno agli intervalli privati e speciali verso un indirizzo di `internet_users`. Un dispositivo di una rete rimossa che continua a trasmettere viene scartato al ricaricamento, la sua voce conntrack non lo tiene aperto
2. indirizzi in `node_addrs`: rifiuto
3. la VPN del cluster: rifiuto
4. da un indirizzo di `lan_users` nella rete VPN verso una rete di `lan_networks`, non verso i tunnel: accetta, contatore `lan_accepted`. Solo con un elenco e l'accesso attivo
5. intervalli privati e speciali: rifiuto
6. il resto, Internet, da un indirizzo di `internet_users` nella rete VPN: accetta, contatore `exit_accepted`. Solo con `full_tunnel` attivo

La policy scarta ciò che rimane. Quindi con la sola LAN, Internet viene scartato. Le catene `exit` ed `exit_nat` si caricano quando `full_tunnel` è attivo o l'elenco non è vuoto, in un'unica transazione. Se fallisce, `exit` viene svuotata: la LAN e Internet si chiudono, i nodi restano aperti attraverso il collegamento. Se falliscono le regole di base, anche `exit` viene svuotata. I nodi mantengono allora le regole di inoltro caricate in precedenza, e `configure-module` fallisce con un errore nel log. Gli eventi e `add-spoke` si limitano a registrarlo nel log. Un ricaricamento può fallire anche prima che una regola cambi: `podman exec` fallisce, `s2s.env` manca, oppure lo svuotamento fallisce. Le vecchie regole potrebbero allora essere ancora caricate, quindi una rete rimossa potrebbe essere ancora aperta. L'errore lo segnala, con lo stato caricato quando l'hub riesce a leggerlo. `lan_state` ed `exit_state` leggono le regole caricate: con l'accesso disattivato o un elenco vuoto, oppure con `full_tunnel` disattivato, sono `open` finché le vecchie regole accettano ancora la LAN o Internet. Salvare di nuovo.

`node_addrs` contiene gli indirizzi del nodo hub, più gli indirizzi di ogni nodo dell'hub e di ogni Samba DC condiviso che si trovano all'interno di una rete elencata. Un indirizzo pubblico di un nodo resta raggiungibile attraverso l'uscita Internet, come prima.

I percorsi nel pod:

| Destinazione | Rotta nel pod | Risultato |
| --- | --- | --- |
| Un dispositivo della LAN principale | rotta connessa sull'interfaccia del pod | accettato, mascherato, pasta apre la connessione dal nodo |
| Un dispositivo dietro una seconda scheda | rotta predefinita del pod | accettato, il nodo sceglie la scheda, il dispositivo vede l'indirizzo del nodo su quella scheda |
| Un DC di un nodo, in una LAN elencata | la sua /32 sul collegamento prevale sulla rotta LAN | accettato dalla regola del collegamento, il DC vede l'indirizzo VPN |
| Lo stesso DC, collegamento interrotto | la rotta LAN | rifiutato, è in `node_addrs` |
| Un DC del nodo hub, collegamento interrotto | pref 52 | unreachable |
| SSH o 9100 di un nodo, tramite il suo indirizzo LAN | la rotta LAN | rifiutato, è in `node_addrs` |

L'hook `client-connect` invia una rotta per ogni rete elencata a un account con il diritto LAN, con `full_tunnel` attivo o disattivato. Salta una rete che contiene `trusted_ip`, l'indirizzo da cui si connette l'utente. Quando `trusted_ip` è privato e la sessione non ha il tunnel completo, salta anche una rete che contiene un indirizzo di `hub_addresses` in `push.json`: l'indirizzo principale del nodo, e l'host se è un indirizzo. Altrimenti la rotta verso il server entrerebbe nel tunnel e la VPN si interromperebbe. Con `full_tunnel` attivo, il client mantiene una rotta host verso il suo server. L'hook registra ogni rotta saltata con il nome dell'account.

Con `lan_access` disattivato, l'elenco resta salvato, ma `push.json` e `firewall.env` sono quelli di un elenco vuoto, byte per byte: nessuna rotta, nessuna regola, e nessun nodo può tenere chiusa la LAN. Il modulo legge l'elenco tramite un'unica funzione, che restituisce un elenco vuoto quando l'accesso è disattivato. I container e i loro script non conoscono l'impostazione.

L'hook salta anche la /32 di un DC quando quell'indirizzo è in `hub_addresses` e `trusted_ip` è privato: l'utente è in ufficio, e il DC è anche il server. Lo fa anche con `full_tunnel` attivo: la /32 inviata è uguale alla rotta host del client verso il suo server, e prevale. L'utente raggiunge allora il DC sulla LAN. Samba accetta solo un indirizzo privato, quindi un utente su Internet non lo usa mai come indirizzo del server.

L'elenco non è in `server.env`: una modifica riscrive `push.json` e `firewall.env`, poi ricarica le regole, senza riavvio. Una rete rimossa viene chiusa prima che l'azione termini. Una nuova rotta arriva alla connessione successiva. Le rotte vengono inviate anche mentre la LAN è chiusa: una modifica delle opzioni inviate fa sì che NetworkManager perda le sue rotte alla riconnessione successiva.

`get-configuration` restituisce `lan_state`, `off`, `open`, `closed` o `unknown`, e `lan_blocked_by`. Con l'accesso disattivato, `lan_state` è `off`, oppure `open` finché le vecchie regole sono ancora caricate dopo un salvataggio fallito, e `lan_blocked_by` è vuoto. `exit_state` resta solo per Internet: è `off` quando è attiva solo la LAN.

#### Indirizzi dei nodi

Ogni istanza pubblica `OVPN_NODE_ADDRS` nel proprio ambiente: tutti gli indirizzi IPv4 della sua macchina. Lo fa anche un hub: potrebbe essere stato un nodo di un altro hub, che lo mantiene nel proprio elenco fino a `remove-spoke`. Se non possono essere letti, resta l'ultimo valore. Il core copia l'ambiente in Redis solo quando un'azione termina, quindi l'istanza scrive anche subito la chiave nel Redis del leader, poi pubblica `spoke-changed`. Non fa nulla quando il valore non è cambiato e l'ultimo tentativo è andato a buon fine. La connessione al leader rinuncia dopo 2 secondi, senza nuovi tentativi: un'unità si avvia anche quando il leader è spento. Un tentativo fallito lascia `node-addrs-pending` nella directory di stato, e il successivo avvio, salvataggio o evento invia di nuovo il valore. Un'istanza pubblica all'avvio delle sue unità, a ogni salvataggio, a `request-spoke-certificate`, dopo un ripristino, una clonazione o uno spostamento, all'aggiornamento, e quando un hub pubblica `hub-changed`. Quindi un salvataggio dell'hub rinfresca tutti i suoi nodi.

Finché un nodo dell'hub non ha pubblicato nulla, l'hub tiene chiusa l'intera LAN e lo nomina in `lan_blocked_by`. L'uscita Internet e i nodi restano aperti. Un nodo la cui istanza ha lasciato il cluster non conta. Durante uno spostamento, l'originale e la copia condividono l'uuid: l'hub rifiuta gli indirizzi di entrambi. Un indirizzo aggiunto in seguito a un nodo è aperto fino al suo successivo aggiornamento.

### Diritti di ogni account

Ogni account ha un diritto Internet e un diritto LAN. Il modulo li scrive in `/run/ovpn/rights.json`, a ogni avvio e a ogni modifica di un account: `{"alice": {"allow_internet": true, "allow_lan": false}}`. Ogni account è elencato, con entrambe le chiavi. `accounts.json` conserva solo `false`: un diritto concesso non ha alcuna chiave, quindi un account creato prima dei diritti li ha entrambi.

La tabella `inet roadwarrior` contiene due insiemi di indirizzi VPN, `internet_users` e `lan_users`. Le regole di uscita sopra accettano un indirizzo solo se è nell'insieme del diritto, e le regole di risposta accettano un pacchetto solo verso un indirizzo dell'insieme. Le opzioni inviate sono una comodità, gli insiemi sono la protezione: un account senza il diritto Internet non fa uscire nulla con `redirect-gateway` nel suo profilo, e uno senza il diritto LAN non riceve risposta dalla LAN con la rotta aggiunta a mano. Gli insiemi seguono solo i diritti, non le impostazioni dell'hub: una LAN aperta in seguito funziona per le sessioni aperte. Le regole del collegamento e le regole del DC vengono prima dell'uscita e non leggono gli insiemi.

Gli hook:

- `client-connect`, `ovpn-connect`, viene eseguito prima delle opzioni inviate. In un'unica transazione nft toglie l'indirizzo VPN da entrambi gli insiemi, poi lo aggiunge agli insiemi dei diritti. Così un indirizzo non conserva mai un diritto del suo ultimo utente. Solo un chiaro `true` in `rights.json` concede un diritto: un file mancante o danneggiato, un account che non vi figura o un altro valore non ne concede nessuno, e registra una riga nel log. Se nft fallisce, la sessione non riceve alcun diritto neppure nelle opzioni inviate. L'hook legge allora gli insiemi: se l'indirizzo è ancora in uno di essi, o gli insiemi non possono essere letti, rifiuta l'accesso con `error`. Altrimenti la sessione raggiunge solo i nodi.
- `client-disconnect`, `ovpn-disconnect`, toglie l'indirizzo da entrambi gli insiemi, poi registra la disconnessione. La registra anche quando nft fallisce, e annota l'errore nel log. Viene eseguito anche dopo un accesso rifiutato.
- OpenVPN esegue gli hook senza alcun `PATH`: chiamano `/usr/sbin/nft`.

La verifica dell'ufficio per le rotte LAN legge il tunnel completo della sessione, non quello dell'hub: un account senza il diritto Internet non ha una rotta host verso il suo server.

`ovpn-firewall start` svuota gli insiemi, nella transazione delle regole di base. Lo esegue solo il server utenti, quando si avvia, prima che il suo tunnel esista: nessuna sessione è aperta, e un crash del server lascia indirizzi che nessun hook di disconnessione ha rimosso. Un semplice `ovpn-firewall`, eseguito dal server di collegamento, da un salvataggio o da un evento, conserva gli insiemi. Quindi un riavvio del server di collegamento, un salvataggio e una modifica dell'elenco LAN mantengono i diritti delle sessioni aperte.

A un secondo accesso dello stesso account, o a un riavvio leggero del client, OpenVPN esegue prima l'hook di disconnessione della vecchia sessione, poi l'hook di connessione di quella nuova, che parte solo dopo che il primo è terminato. Così la vecchia sessione non rimuove mai l'indirizzo di quella nuova.

`set-account-rights` scrive i file, poi esegue `ovpn-mgmt enforce NAME` nel server utenti. Per ogni sessione aperta dell'account confronta gli insiemi con `rights.json`. Un indirizzo presente nell'insieme di un diritto che l'account ha perso esce prima da quell'insieme, poi ogni sessione dell'account viene chiusa, come con `disable-account`. Così l'accesso si chiude subito, anche se il client ignora il comando di chiusura. `enforce` si limita a togliere un indirizzo da un insieme, non ne inserisce mai: l'indirizzo potrebbe già appartenere a un altro account. Se gli insiemi non possono essere letti, le sessioni si chiudono quando all'account manca un diritto. Un diritto concesso non ha effetto fino al successivo accesso. Una rimozione o una chiusura fallita fa fallire l'azione. Nessuna sessione aperta non è un errore, e non lo è neppure un server che non risponde ancora sul suo socket di gestione: allora nessuna sessione è aperta.

Dopo una chiusura fallita l'indirizzo è già fuori dagli insiemi, quindi un semplice `enforce` non troverebbe nulla da fare. `set-account-rights` tiene l'account in `rights-kill-pending.json` nella directory di stato, e la chiamata successiva esegue `ovpn-mgmt enforce NAME --retry`: chiude le sessioni se all'account manca ancora un diritto. Una chiamata che riesce, o che trova il server arrestato, toglie l'account dall'elenco. Una chiamata senza chiusure in sospeso non chiude nessuno quando nessun insieme contiene un indirizzo di troppo.

### Riconnessione dopo un'interruzione

Un client mantiene il suo tun durante una riconnessione (`persist-tun`). Con tutto il traffico nel tunnel, una nuova richiesta DNS per l'host del server finirebbe nel tunnel morto, e il client non ritornerebbe mai. Quindi con `full_tunnel` attivo, il profilo contiene anche `preresolve`: il client risolve l'host prima di connettersi, e conserva quell'indirizzo. La riga è nel profilo singolo e in entrambi i profili dello zip.

`preresolve` viene omesso con `full_tunnel` disattivato. Un client in split tunnel segue allora un hub che riceve un nuovo indirizzo. Con `preresolve`, un client deve essere riavviato a mano dopo che l'hub è passato a un altro indirizzo.

Un profilo creato mentre `full_tunnel` era disattivato non ha `preresolve`: occorre scaricarlo di nuovo. NetworkManager ignora `preresolve`. Con un nome host nel profilo, può restare bloccato dopo una lunga interruzione: spegnere e riaccendere la VPN.

### Indirizzi VPN stabili

Il server utenti salva l'indirizzo VPN di ogni account in `/etc/openvpn/ipp.txt`, ogni 30 secondi e quando si arresta. Un account riceve lo stesso indirizzo dopo un riavvio dell'hub. NetworkManager perde le rotte del tunnel quando una riconnessione porta un altro indirizzo, e invia allora il traffico fuori dal tunnel. Questo vale anche con `full_tunnel` disattivato. Il file non può aiutare una sessione di NetworkManager aperta mentre cambia `full_tunnel`: le opzioni inviate cambiano, ed essa perde le rotte allo stesso modo finché l'utente non spegne e riaccende la VPN.

OpenVPN tratta il file come un suggerimento:

- Un indirizzo assegnato per la prima volta negli ultimi 30 secondi prima di un crash può andare perso.
- Un altro account che si connette per primo prende un indirizzo libero, non uno già noto.
- Quando tutti gli indirizzi sono noti, viene riassegnato quello liberato per primo. Usare una rete più grande del numero di account.
- Un account rimosso conserva la sua riga finché l'indirizzo non serve.
- Le righe esterne a una nuova rete vengono ignorate.

Il file si trova nel volume del server, quindi segue un riavvio, un aggiornamento, un backup, una clonazione e uno spostamento. Nessun diritto o filtro può fare affidamento su di esso: gli hook ricevono l'indirizzo reale della sessione.

## Riservare un'app ai client VPN

L'hub non fa NAT verso i nodi e Traefik è eseguito sulla rete dell'host, quindi vede il vero indirizzo VPN del client, per esempio `10.8.0.2`. Una rotta HTTP con "Consenti l'accesso da" impostato sulla rete VPN accetta allora solo i client VPN.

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

Perché funzioni, il client deve raggiungere l'app attraverso la VPN. È il compito del DNS descritto di seguito.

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

I nomi delle rotte HTTP e l'FQDN del nodo hub si risolvono nell'indirizzo dello spoke del nodo che li serve. Il loro traffico entra nella VPN e Traefik vede `10.8.0.x`. Senza il resolver della VPN, lo stesso nome restituisce l'indirizzo pubblico: il traffico aggira il tunnel e un'app riservata alla VPN risponde 403.

Il server invia il resolver in diversi modi, così ogni client ne trova uno che conosce:

- `dhcp-option DNS 10.8.0.1`, per ogni client;
- `dhcp-option DOMAIN <domain>`, così NetworkManager e Windows inviano quei domini al resolver della VPN;
- `dns server 0 address` e `resolve-domains`, lo split DNS dei client OpenVPN 2.6. `resolve-domains` viene omesso quando `full_tunnel` è attivo, così questi client inviano ogni nome al resolver della VPN;
- `dns search-domains`: un client OpenVPN 2.7 scarta le righe `dhcp-option DOMAIN` quando riceve opzioni `dns`, e le ricostruisce da questo elenco per NetworkManager.

OpenVPN scarta una riga di opzione più lunga di 256 caratteri, quindi `resolve-domains` e `search-domains` sono divisi su più righe. Il client le unisce.

I domini sono i domini padre dei nomi delle rotte e dell'FQDN del nodo, più il realm Samba quando il file server è aperto. Quando l'host della VPN condivide uno di questi domini, vengono inviati i nomi host completi invece del dominio.

L'host del server VPN è escluso di proposito. Un client che mantiene il resolver della VPN durante una riconnessione cercherebbe altrimenti il server dentro il tunnel. Questo non vale quando `full_tunnel` è attivo: il client allora chiede ogni nome attraverso la VPN, compreso quello del server.

Quando una rotta HTTP viene aggiunta o rimossa, l'evento `hosts-changed` riscrive l'elenco di dnsmasq. L'hook `client-connect` del server invia le rotte e i domini, riletti a ogni sessione: un nuovo dominio raggiunge un client alla sua connessione successiva, senza riavviare il server.

## Client Windows nel dominio

Con `expose_samba` attivo, la VPN apre le porte del controller di dominio, NTP compreso, e il realm viene risolto attraverso il tunnel.

- Un computer già unito al dominio apre la sessione con le credenziali memorizzate, poi l'utente connette la VPN. Da quel momento Kerberos, le condivisioni e i criteri di gruppo funzionano, i criteri al loro successivo aggiornamento.
- Un accesso di rete prima della sessione, per un nuovo utente o una password scaduta, richiede la VPN attiva prima che Windows chieda la password. Lo consente solo la modalità `certificate`, con il profilo avviato dal servizio OpenVPN: le verifiche di password e TOTP vanno perse.
- L'unione di un computer al dominio attraverso la VPN non è stata provata.

## Usare la VPN

Il profilo non contiene alcuna impostazione DNS: il server la invia a ogni connessione. Che cosa ne faccia il client dipende dal client.

- NetworkManager, OpenVPN Connect, OpenVPN GUI su Windows e Tunnelblick la applicano da soli.
- Il comando `openvpn` su Linux non modifica da solo il resolver. Eseguirlo con l'helper systemd-resolved della propria distribuzione, per esempio:

      openvpn --config alice@vpn.example.org.ovpn --script-security 2 \
        --up /etc/openvpn/update-systemd-resolved --down /etc/openvpn/update-systemd-resolved --down-pre

Verificare dal client, una volta connessi, con `app.example.org` una rotta HTTP del nodo hub:

1. Il nome restituisce l'indirizzo dello spoke del nodo.

       resolvectl query app.example.org      # Linux with systemd-resolved
       nslookup app.example.org              # Windows, macOS

   Ci si aspetta `10.8.1.2`. Un indirizzo pubblico significa che il client non usa il resolver della VPN.

2. I pacchetti passano attraverso il tunnel.

       ip route get 10.8.1.2                 # Linux: dev tun0
       route print                           # Windows: 10.8.1.0 on the VPN adapter

3. Traefik vede l'indirizzo VPN. Aprire l'app: con "Consenti l'accesso da" impostato sulla rete VPN risponde, senza la VPN risponde 403.

Se il nome restituisce ancora l'indirizzo pubblico, svuotare la cache DNS del client (`resolvectl flush-caches`, `ipconfig /flushdns`) e verificare che il browser non usi un proprio DNS over HTTPS.

## Un hub e i suoi nodi

L'hub è l'istanza a cui si connettono gli utenti, con un solo profilo. Ogni altro nodo che serve app esegue un'istanza con il ruolo "nodo di un hub", uno spoke. Lo spoke non ha utenti né porta pubblica: si unisce all'hub tramite la VPN del cluster. Gli utenti dell'hub raggiungono allora le app e il Samba DC di ogni spoke.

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

Il core non inoltra mai tra due zone di un nodo. L'hub esegue quindi i suoi due tunnel in un namespace di rete privato, di proprietà del modulo, e inoltra lì con le proprie regole nft. Il firewall del nodo non è coinvolto. Le regole permettono a un utente di aprire una connessione verso un nodo, e nient'altro a meno che `full_tunnel` sia attivo: gli utenti non si raggiungono mai tra loro, e un nodo non apre mai una connessione verso un utente.

L'hub non fa NAT verso i nodi. Ogni nodo vede il vero indirizzo VPN del client, per esempio `10.8.0.5`, e una rotta HTTP di qualsiasi nodo filtra con "Consenti l'accesso da" impostato sulla rete VPN. Il tun dello spoke prende il prefisso di entrambe le reti, qui `/23`, così le risposte ritornano nel tunnel senza rotte aggiuntive.

L'hub esegue anche uno spoke per il proprio nodo: dal namespace privato, le app del nodo si raggiungono come quelle degli altri.

### Indirizzi

Il collegamento usa la rete adiacente alla rete VPN, nella stessa supernet. Con `10.8.0.0/24`:

| Indirizzo | Ruolo |
|---|---|
| `10.8.0.1` | server utenti e resolver dell'hub |
| `10.8.0.2` e successivi | utenti |
| `10.8.1.1` | server di collegamento dell'hub |
| `10.8.1.2` | spoke del nodo hub |
| `10.8.1.3` e successivi | spoke degli altri nodi, nell'ordine in cui si uniscono |

La convalida dell'hub rifiuta una rete VPN la cui supernet si sovrappone a una rete di un nodo o alla VPN del cluster. Rifiuta anche una rete la cui rete adiacente è pubblica: quella adiacente a `192.168.0.0/16` è `192.169.0.0/16`.

### DNS

Il resolver dell'hub risponde a ogni nome di app con l'indirizzo dello spoke del nodo che la serve. Quando uno spoke apre il suo Samba DC, il realm viene inoltrato al DC, e l'hub invia una rotta verso l'indirizzo del DC attraverso quel nodo.

I nomi provengono dalle rotte reali di ogni Traefik, lette con `list-routes`. L'insieme degli host di Traefik conserva il nome di una rotta spostata su un altro nodo, quindi manderebbe gli utenti su un nodo senza quella rotta. Quando un nome ha una rotta su due nodi, vince il nodo dell'hub: si tratta di una configurazione errata o di una clonazione in corso, quindi l'hub non lo segnala.

L'hub risolve di nuovo i nomi in seguito a tre eventi. `hosts-changed` arriva da Traefik quando cambia il suo insieme di host. `module-removed` conclude uno spostamento, una clonazione o un ripristino con sostituzione, che lasciano invariato l'insieme degli host: le rotte del modulo rimosso vengono escluse, perché Traefik potrebbe ancora elencarle per un momento. `spoke-changed` arriva da un nodo dell'hub quando le sue impostazioni vengono salvate o i suoi indirizzi cambiano: l'hub rilegge nell'ambiente del nodo se condivide il suo Samba DC, l'unico posto in cui ciò è impostato, e invia o ritira la rotta verso il DC. Il core copia l'ambiente in Redis solo quando un'azione termina. Quindi il nodo scrive `OVPN_EXPOSE_SAMBA` e `OVPN_EXPOSE_SSH` nel Redis del leader prima di pubblicare, e l'hub legge i propri valori dal proprio ambiente. Un solo salvataggio è sufficiente. Legge anche gli indirizzi del nodo, vedere [Indirizzi dei nodi](#indirizzi-dei-nodi). `module-added` qui è inutile, il nuovo modulo non ha ancora alcuna rotta.

### Unione all'hub

Nessuna istanza ha diritti su un'altra. Un nodo scrive solo le proprie chiavi in Redis: il suo ambiente, e `spoke-changed` sul proprio canale di eventi. Un hub pubblica `hub-changed` sul proprio canale. Un grant come `roadwarrior@any` corrisponde anche all'istanza stessa e sostituisce il suo ruolo `selfadm`: il ripristino e la clonazione non potrebbero più chiamare `configure-module`. La richiesta viene portata dall'amministratore, o dall'interfaccia del nodo:

1. `request-spoke-certificate` sul nodo genera la sua chiave, una sola volta, e restituisce una richiesta di certificato. La chiave non lascia mai il nodo.
2. `add-spoke` sull'hub la firma con la CA del collegamento, distinta dalla CA degli utenti, e restituisce l'indirizzo del nodo.
3. `configure-module` sul nodo riceve quella risposta come `join`.

Il nodo conserva la risposta nel suo backup, quindi un ripristino o un nuovo salvataggio non richiedono una nuova unione. L'hub e i suoi nodi si riconoscono tramite l'uuid del modulo: un ripristino sul posto cambia il module id, mai l'uuid. Uno spoke segue il suo hub quando questo si sposta: il suo client esce quando l'hub smette di rispondere, e al successivo avvio legge l'indirizzo nella VPN del cluster e la porta dell'hub. Un hub clonato con un nuovo uuid richiede che i nodi si uniscano di nuovo. Un nodo clonato con un nuovo uuid scarta l'unione che ha copiato, così non si impossessa del collegamento del suo originale: unirlo di nuovo dalle sue impostazioni. Un nodo ripristinato prima del suo hub resta arrestato. Un hub pubblica `hub-changed` a ogni salvataggio, e a quel punto il nodo si avvia.

`remove-spoke` sull'hub revoca il certificato di un nodo e termina il suo collegamento tramite il socket di gestione del server di collegamento. Il server di collegamento legge la nuova lista di revoca alla connessione successiva. Il nodo continua a tentare finché il suo ruolo non cambia.

### Le azioni sui nodi lasciano gli utenti connessi

L'amministratore lavora spesso attraverso la VPN. Quindi `add-spoke`, `remove-spoke` e gli eventi non riavviano mai il server utenti: le nuove rotte e i nuovi domini si applicano alla successiva sessione di ogni client. Si riavvia solo il server di collegamento, quando cambia la rotta verso un Samba DC. Il server utenti si riavvia solo quando `configure-module` modifica le sue impostazioni. Un salvataggio dell'hub mantiene il certificato dello spoke del proprio nodo finché è valido, così il collegamento di quel nodo resta attivo.

### Velocità di trasferimento

Un pacchetto attraversa tre processi OpenVPN, il server utenti, il server di collegamento e lo spoke, e due traduzioni di pasta. Su macchine virtuali di prova un client ha raggiunto circa 300 Mbit/s verso un altro nodo, su HTTP, HTTPS e SMB, contro circa 880 Mbit/s di un server OpenVPN sulla rete dell'host. Le app del nodo hub seguono lo stesso percorso. Il DCO del kernel ridurrebbe questo costo, ma un modulo rootless non può aggiungere un peer DCO.

## Clonazione e spostamento

Una clonazione o uno spostamento copiano la PKI, gli account, i segreti degli autenticatori e la cronologia. La nuova istanza crea il proprio tun e la propria zona sul nodo di destinazione, e un hub la propria porta pubblica. I profili mantengono il vecchio host. Tornano a funzionare quando il nome host punta al nuovo nodo, oppure dopo un nuovo download se l'host era un indirizzo IP. Finché l'istanza originale è ancora in esecuzione sullo stesso nodo, la copia non può usare la stessa porta e la stessa rete, e resta arrestata finché l'originale non viene rimosso.
