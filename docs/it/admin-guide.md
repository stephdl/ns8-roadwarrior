# Guida per l'amministratore

[English](../admin-guide.md) · [Français](../fr/admin-guide.md) · [Español](../es/admin-guide.md) · **Italiano** · [Deutsch](../de/admin-guide.md)

Questa guida è per l'amministratore NS8 che gestisce la VPN. Gli utenti della VPN hanno una propria
[guida utente](user-guide.md). Per gli sviluppatori del modulo c'è [come funziona la
rete](network.md).

Gli esempi usano l'hub `roadwarrior1` e un secondo nodo con `roadwarrior2`.

## Installazione

Il modulo richiede NethServer 8 core 3.26.0 o successivo, su Rocky Linux 9 o Debian 13. I core
precedenti non possono fornire il dispositivo tun a un container rootless su Debian 13
(NethServer/ns8-core#1422).

```sh
add-module ghcr.io/stephdl/roadwarrior:latest 1
```

L'output restituisce il nome dell'istanza, per esempio `roadwarrior1`. Il modulo scarica una seconda
immagine, `ghcr.io/stephdl/roadwarrior-server`, che esegue OpenVPN e dnsmasq. Su un nodo può
funzionare una sola istanza.

## Un hub e i suoi nodi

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

Ogni istanza è un hub, l'impostazione predefinita, oppure un nodo di un hub. Un hub è una VPN a
sé, con la propria porta, rete, account e modalità di accesso. Da solo, serve le app del proprio
nodo. Un nodo di un hub aggiunge il proprio nodo a quella VPN: non ha utenti e non apre nessuna
porta pubblica.

Un cluster può eseguire una sola VPN per tutti i nodi, oppure VPN separate: altri utenti, un
altro dominio utente o un'altra modalità di accesso.

Su macchine virtuali di prova, un client ha raggiunto circa 300 Mbit/s verso un altro nodo, su HTTP,
HTTPS e SMB. Aspettarsi lo stesso per le app del nodo hub: il loro traffico segue lo stesso
percorso.

Per costruire una VPN per più nodi:

1. Installare un'istanza per ogni nodo che esegue app da raggiungere.
2. Configurare un'istanza come hub: host, porta, rete e modalità di accesso. Farlo per primo: un
   nodo può unirsi solo a un hub che esiste.
3. Su ogni altro nodo, aprire Impostazioni, scegliere **Nodo di un hub** e selezionare l'hub. Il
   nodo vi si unisce con un solo salvataggio.

La pagina **Nodi** dell'hub elenca i suoi nodi, che cosa condivide ciascuno e lo stato del loro
collegamento. Su un nodo di un hub, le pagine Account, Sessioni e Nodi mostrano un pulsante che apre
la stessa pagina sull'hub. Dalla riga di comando:

```sh
api-cli run module/roadwarrior1/list-spokes
api-cli run module/roadwarrior1/remove-spoke --data '{"module_id": "roadwarrior2"}'
```

Per unire un nodo dalla riga di comando, portare la richiesta del nodo all'hub, poi riportare la
risposta:

```sh
csr=$(api-cli run module/roadwarrior2/request-spoke-certificate | jq .csr)
join=$(api-cli run module/roadwarrior1/add-spoke --data "{\"module_id\": \"roadwarrior2\", \"csr\": $csr}")
api-cli run module/roadwarrior2/configure-module --data "{\"mode\": \"spoke\", \"hub\": \"roadwarrior1\", \"expose_samba\": true, \"join\": $join}"
```

`add-spoke` firma solo una richiesta creata da quella stessa istanza. Una richiesta intestata a
un'altra istanza fallisce con `csr_mismatch`.

## Impostazioni

Compilare la pagina Impostazioni, oppure eseguire `configure-module` sull'hub:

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

`host`, `port`, `network` e `auth_mode` sono obbligatori su un hub. Un nodo di un hub invia solo
`mode`, `hub`, `expose_samba` ed `expose_ssh`.

### Campi

Questi campi valgono per un hub e per un nodo di un hub:

- `mode`: `hub` (predefinito) oppure `spoke`, un nodo di un hub.
- `hub`: con `spoke`, l'istanza dell'hub a cui si unisce questo nodo, come `roadwarrior1`.
- `expose_samba`: apre le porte del controller di dominio Samba del nodo, e invia una rotta verso di
  esso. Vedere [Un controller di dominio sul nodo hub](#un-controller-di-dominio-sul-nodo-hub).
- `expose_ssh`: accetta SSH dagli utenti della VPN, sulle porte dove sshd risponde.

Questi campi sono solo per un hub:

- `host`: nome o indirizzo a cui si connettono i client. La prima volta, la pagina Impostazioni
  propone l'FQDN del nodo. Preferire un nome dedicato, come `vpn.example.org`: vedere [DNS](#dns).
- `port`: porta UDP, da 1024 a 65535. Deve essere libera sul nodo. Inoltrarla sul router, verso il
  nodo.
- `network`: rete IPv4 privata da /16 a /28, come `10.8.0.0/24`. L'hub usa anche la rete adiacente
  per collegare i nodi, qui `10.8.1.0/24`. Questa coppia non deve sovrapporsi alla rete del cluster
  o a una rete del nodo, ed entrambe le metà devono essere private. Scegliere una rete più grande
  del numero di account, così ogni account mantiene il suo indirizzo VPN.
- `auth_mode`: `certificate`, oppure `certificate_password` per verificare anche la password del
  dominio utente.
- `user_domain`: il dominio utente, obbligatorio con `certificate_password`.
- `totp_required`: rifiuta gli account senza autenticatore. Richiede `certificate_password`.
- `full_tunnel`, **Invia tutto il traffico attraverso l'hub**: invia a Internet tutto il traffico
  degli utenti attraverso l'hub. Vedere [Tutto il traffico attraverso
  l'hub](#tutto-il-traffico-attraverso-lhub).
- `require_post_quantum`, **Richiedi lo scambio di chiavi post-quantistico**: accetta solo le app
  VPN che lo offrono. Disattivato per impostazione predefinita. Vedere [Richiedere lo scambio di
  chiavi post-quantistico](#richiedere-lo-scambio-di-chiavi-post-quantistico).
- `lan_access`, **Apri la rete locale dell'hub alla VPN**: apre agli utenti le reti di
  `lan_networks`. Vedere [Reti dietro l'hub](#reti-dietro-lhub).
- `lan_networks`, **Reti o indirizzi da aprire**: le reti private dietro il nodo hub, come
  `["192.168.1.0/24"]`. Un singolo indirizzo viene salvato come /32. Vuoto per impostazione
  predefinita.

Quando una richiesta omette un campo, `full_tunnel`, `require_post_quantum`, `lan_access` e
`lan_networks` mantengono il valore salvato. `totp_required`, `expose_samba` ed `expose_ssh`
diventano false.

Che cosa raggiungono gli utenti della VPN:

```mermaid
flowchart LR
    U["VPN user"] --> H["hub"]
    H --> N["nodes of the hub<br/>web apps"]
    H -. "with expose_samba" .-> S["Samba domain controllers"]
    H -. "with expose_ssh" .-> SSH["SSH of the nodes"]
    H -. "with lan_access" .-> L["LAN behind the hub node"]
    H -. "with full_tunnel" .-> I["Internet"]
```

Le porte aperte su un nodo:

| Porta | Aperta |
| --- | --- |
| 80/tcp, 443/tcp | sempre, Traefik |
| 53/tcp, 53/udp | sempre, il resolver |
| Porte Samba, NTP 123/udp | con `expose_samba` |
| SSH | con `expose_ssh`, altrimenti rifiutata |

La porta SSH è quella su cui sshd risponde tra le porte aperte dal firewall del nodo. Il modulo
la verifica a ogni salvataggio: dopo aver spostato sshd, salvare di nuovo le impostazioni.

### Richiedere lo scambio di chiavi post-quantistico

Per impostazione predefinita gli utenti si connettono con il miglior scambio di chiavi che la
loro app conosce. Un'app recente usa `X25519MLKEM768`, che un futuro computer quantistico non può
violare. Un'app più vecchia usa `X25519`, e il suo traffico, se registrato oggi, potrebbe essere
letto in seguito.

Con **Richiedi lo scambio di chiavi post-quantistico** attivo, nella sezione **Sicurezza della
connessione** della pagina Impostazioni, il server utenti rifiuta un'app che non offre
`X25519MLKEM768` o è limitata a TLS 1.2. È il caso delle app compilate con una versione di OpenSSL
precedente alla 3.5, come quelle di Debian 12 o Ubuntu 24.04. L'app rifiutata mostra al massimo
`TLS handshake failed`, quindi avvisare gli utenti prima di attivare l'opzione.

Prima della modifica, elencare le connessioni che verrebbero interrotte. Eseguire questo comando sul
nodo hub:

```sh
journalctl -t ovpn-server -g "key agreement" | grep -v "key agreement: X25519MLKEM768"
```

Dopo la modifica, cercare i client rifiutati. Non completano mai l'handshake, quindi il primo
comando non li mostra:

```sh
journalctl -t ovpn-server -g "no suitable key share|no shared cipher"
```

`no suitable key share` indica un'app limitata a X25519, `no shared cipher` un'app limitata a TLS
1.2.

La modifica dell'interruttore riavvia l'hub: ogni sessione e il collegamento dei nodi cadono una
volta, poi ritornano, tranne le app più vecchie. Gli utenti mantengono il loro profilo. Disattivarlo
permette di nuovo a ogni app di connettersi. Il collegamento dei nodi richiede sempre lo scambio
post-quantistico, con o senza questo interruttore.

### Un controller di dominio sul nodo hub

Un controller di dominio può funzionare sullo stesso nodo dell'hub, anche sull'indirizzo
principale del nodo. Con `expose_samba` attivo, gli utenti lo raggiungono attraverso la VPN, ed
esso vede il loro indirizzo VPN. Salvare di nuovo le impostazioni dell'hub dopo aver aggiunto un
controller di dominio o cambiato il suo indirizzo.

Che cosa apre il suo indirizzo dipende da dove si trova:

- Sulla scheda principale del nodo, indirizzo principale o un secondo indirizzo: solo le porte Samba
  e il ping. SSH, cluster-admin su 80 e 443, 9090 e 9100 restano chiusi, anche con `expose_ssh`
  attivo.
- Su un'altra scheda, o su un altro nodo: le porte della tabella sopra. 80 e 443 sono aperte,
  cluster-admin compreso, e SSH con `expose_ssh` attivo. 9090 e 9100 restano chiuse.

La VPN prende il traffico verso l'indirizzo di un controller di dominio condiviso, spesso
l'indirizzo LAN del suo nodo. SSH verso quell'indirizzo allora fallisce, salvo nel secondo caso con
`expose_ssh` attivo. SSH verso l'indirizzo pubblico del nodo continua a funzionare.

Un utente in ufficio, su una rete privata, non riceve alcuna rotta verso il controller di dominio
quando questo è anche l'indirizzo del server. Il computer lo raggiunge direttamente sulla LAN, e il
realm continua a essere risolto attraverso la VPN.

Se il router dell'ufficio nasconde l'origine delle connessioni che inoltra da Internet all'hub, ogni
utente sembra un utente in ufficio. Gli utenti esterni allora non raggiungono questo controller di
dominio.

### Tutto il traffico attraverso l'hub

Con `full_tunnel` attivo, gli utenti raggiungono Internet attraverso l'hub, con l'indirizzo pubblico
del nodo hub. Da tenere presente:

- Nessuna porta è filtrata verso Internet. Lo spam o un attacco da un portatile infetto esce con
  l'indirizzo del nodo.
- La LAN dietro il nodo hub resta chiusa, a meno che venga [aperta](#reti-dietro-lhub).
- I client rifiutano IPv6: un sito solo IPv6 non si apre, un sito che ha entrambi si apre via IPv4.
- Le richieste DNS vanno al resolver dell'hub. I client Windows ricevono anche `block-outside-dns`.
  Il comando `openvpn` su Linux richiede un'opzione in più, indicata nella [guida
  utente](user-guide.md#linux-con-il-comando-openvpn).

Una modifica di questa impostazione chiude una volta ogni sessione VPN, quindi farla quando nessuno
è connesso. Dire agli utenti di fare quanto segue ogni volta che la si attiva o disattiva:

- Tutti: scaricare un nuovo profilo. Con l'impostazione attiva, il client ritorna allora da solo
  dopo una lunga interruzione. Con l'impostazione disattivata, il client segue l'hub se il suo
  indirizzo cambia.
- Con NetworkManager: modificare `never-default`, poi spegnere e riaccendere la VPN. Fino ad allora
  la VPN risulta connessa, ma il traffico esce fuori dalla VPN, oppure si perde Internet. La [guida
  utente](user-guide.md#linux-con-networkmanager) riporta i comandi.
- Con il comando `openvpn`: quando l'impostazione è attiva, aggiungere l'opzione DNS della guida
  utente. Il comando si riconnette da solo. Su un sistema Linux con IPv6 disattivato, si arresta con
  `Linux can't add IPv6 to interface tun0` finché l'utente non aggiunge l'opzione della [guida
  utente](user-guide.md#linux-con-il-comando-openvpn).

`get-configuration` restituisce `exit_state`, letto dalle regole caricate:

| `exit_state` | Significato |
| --- | --- |
| `off` | `full_tunnel` è disattivato, o l'istanza è un nodo di un hub |
| `open` | gli utenti raggiungono Internet attraverso l'hub |
| `closed` | l'hub non ha potuto caricare le sue regole. Gli utenti raggiungono i nodi, non Internet |
| `unknown` | il server è arrestato, o le sue regole non sono ancora caricate |

Quando è `closed`, la pagina Impostazioni mostra un errore. Leggere i log del modulo, poi salvare di
nuovo le impostazioni o disattivare l'opzione.

### Reti dietro l'hub

Attivare `lan_access` ed elencare in `lan_networks` le reti che gli utenti possono raggiungere, come
quella di una stampante o di un NAS. Funziona con `full_tunnel` attivo o disattivato, e su una
seconda scheda di rete del nodo. L'uscita Internet non ne ha bisogno.

Prima di compilare l'elenco, aggiornare l'istanza di ogni nodo di questo hub. Ogni nodo pubblica gli
indirizzi della sua macchina, così l'hub può rifiutarli. Finché un nodo non li ha pubblicati, la LAN
resta chiusa per tutti. L'uscita Internet e i nodi restano aperti.

Scegliere le reti:

- Elencare le reti più piccole necessarie, fino a un solo indirizzo. Anche il router di una rete
  elencata è raggiungibile, con la sua pagina di amministrazione.
- Un utente la cui rete di casa usa gli stessi indirizzi di una rete elencata ne raggiunge solo una.
  Preferire una rete di ufficio usata raramente nelle case, non `192.168.0.0/24` o `192.168.1.0/24`.
- Sotto l'elenco, la pagina Impostazioni mostra un pulsante per ogni rete privata delle schede del
  nodo hub che non è ancora elencata. Un clic la aggiunge, e nulla viene salvato finché non si
  salva. Un nodo in un container non ha una scheda propria, quindi non ha alcun pulsante: digitare
  la rete.
- Su un server in affitto, la rete di un pulsante può appartenere al fornitore e ad altri clienti.
  Aggiungerla solo se vi si trovano i propri dispositivi.

Che cosa raggiungono gli utenti:

- I dispositivi vedono l'indirizzo del nodo hub, non l'indirizzo VPN dell'utente. Non possono
  distinguere gli utenti.
- Il nodo hub e ogni nodo di questo hub restano chiusi attraverso la LAN, su tutte le porte. Gli
  utenti li raggiungono attraverso la VPN. Un indirizzo aggiunto in seguito a un nodo viene
  rifiutato solo dopo il riavvio dell'unità VPN di quel nodo, o dopo il salvataggio del nodo o
  dell'hub.
- Un nodo del cluster che non è un nodo di questo hub viene raggiunto come qualsiasi computer della
  LAN, SSH compreso. Renderlo un nodo di questo hub, oppure lasciare la sua rete fuori dall'elenco.
- Un utente in ufficio, su una rete elencata, non riceve alcuna rotta verso di essa: il computer la
  raggiunge direttamente. Lo stesso vale per un utente in un'altra rete privata dell'ufficio quando
  l'indirizzo del server si trova in una rete elencata. I log del modulo indicano l'account e la
  rotta esclusa. Se il router dell'ufficio nasconde l'origine delle connessioni che inoltra da
  Internet all'hub, ogni utente sembra un utente in ufficio e non riceve alcuna rotta verso quella
  rete.
- Un nome della LAN funziona solo quando il nodo hub lo risolve. Con `full_tunnel` disattivato, gli
  utenti inviano all'hub solo i domini delle app: un nome della LAN sotto il dominio padre del nodo
  funziona, un nome come `printer.lan` no. Usare l'indirizzo IP. Con `full_tunnel` attivo, funziona
  ogni nome che il nodo risolve.

Quando si modifica l'elenco, gli utenti restano connessi:

- Una rete rimossa viene chiusa subito, connessioni aperte comprese, anche per un dispositivo che
  continua a trasmettere, come una telecamera.
- Una nuova rete arriva alla connessione successiva di ogni utente.
- Dire agli utenti di NetworkManager di spegnere e riaccendere la VPN. Altrimenti perdono le rotte
  della VPN alla successiva riconnessione automatica, e il loro traffico esce fuori dalla VPN. Il
  comando `openvpn` non richiede nulla.

Quando si disattiva l'accesso, l'hub non ha alcuna rotta né regola per la LAN, e conserva l'elenco
per la volta successiva. Dalla riga di comando:

- `lan_access: true` richiede un elenco, inviato o salvato, altrimenti fallisce con
  `lan_networks_required`.
- Un elenco inviato senza `lan_access` viene solo salvato quando l'accesso è stato disattivato con
  `lan_access: false`. In tutti gli altri casi apre subito la LAN, anche su un hub che non ha mai
  avuto un elenco. Inviare `lan_access: false` con l'elenco per tenerla chiusa.
- `lan_networks: []` senza `lan_access` chiude la LAN, ma non disattiva l'accesso: l'elenco
  successivo la apre di nuovo.

L'aggiornamento che ha aggiunto `lan_access` lo attiva per un hub che aveva già un elenco. Prima di
tornare a una versione che non lo prevede, svuotare l'elenco: quella versione apre un elenco
conservato.

#### Stato della LAN

`get-configuration` restituisce:

- `lan_access`: true quando l'accesso è attivo e l'elenco non è vuoto.
- `lan_networks`: l'elenco salvato, anche quando l'accesso è disattivato. Non dice che la LAN è
  aperta.
- `node_networks`: le reti dei pulsanti.
- `lan_state`: letto dalle regole caricate, vedere sotto.
- `lan_blocked_by`: i nodi che non hanno pubblicato i loro indirizzi. Vuoto quando l'accesso è
  disattivato o l'elenco è vuoto.

| `lan_state` | Significato | Cosa fare |
| --- | --- | --- |
| `off` | l'accesso è disattivato o l'elenco è vuoto, e nessuna regola accetta una rete, oppure l'istanza è un nodo di un hub | nulla |
| `open` | le regole accettano le reti elencate | nulla. Con l'accesso disattivato o un elenco vuoto, un salvataggio fallito ha lasciato caricate le vecchie regole: salvare di nuovo |
| `closed` | l'hub non ha potuto caricare le sue regole, oppure `lan_blocked_by` indica un nodo. Gli utenti raggiungono i nodi, non la LAN | leggere i log del modulo. Aggiornare l'istanza di ogni nodo indicato, o rimuoverlo dall'hub se lo ha lasciato. Poi salvare di nuovo le impostazioni dell'hub |
| `unknown` | il server è arrestato, o le sue regole non sono ancora caricate | avviare il server, o attendere |

Un salvataggio fallisce quando l'hub non riesce a ricaricare le sue regole. Le vecchie regole
potrebbero allora essere ancora caricate, quindi una rete rimossa potrebbe essere ancora aperta. Il
log indica che cosa è caricato quando l'hub riesce a leggerlo, e così fanno `lan_state` ed
`exit_state`: `exit_state` è `open` con `full_tunnel` disattivato quando le vecchie regole sono
ancora caricate. Leggere i log del modulo, poi salvare di nuovo.

Un nodo invia i suoi indirizzi al nodo leader. Mentre il leader è spento, l'hub mantiene i vecchi
indirizzi di un nodo, quindi uno nuovo risponde attraverso la LAN. Se un nodo ha cambiato indirizzo
durante un'interruzione del leader, salvare le impostazioni dell'hub al termine.

### Impostazioni bloccate

Finché esistono account, `host`, `port`, `network` e `auth_mode` non possono cambiare. Host,
porta e richiesta di accesso sono scritti in ogni profilo già inviato, e la rete nelle liste di
accesso delle rotte HTTP. Rimuovere tutti gli account per modificarli.

### Errori di convalida

| Errore | Significato |
| --- | --- |
| `invalid_network` | non è un indirizzo di rete |
| `network_not_allowed` | non è IPv4 privata, o è fuori dall'intervallo da /16 a /28 |
| `network_overlap` | la rete o la sua metà di collegamento si sovrappone alla rete del cluster o a una rete del nodo |
| `link_not_private` | la metà di collegamento è pubblica, come con `192.168.0.0/16` |
| `port_in_use` | un altro servizio usa la porta UDP |
| `host_locked`, `port_locked`, `network_locked`, `auth_mode_locked` | esistono account |
| `user_domain_required`, `user_domain_not_found` | modalità password senza un dominio valido |
| `totp_needs_password` | `totp_required` in modalità certificato |
| `hub_not_found` | l'hub non esiste |
| `not_joined` | inviare la risposta di `add-spoke` come `join` |
| `link_overlap` | la rete di collegamento dell'hub si sovrappone a una rete di questo nodo |
| `accounts_exist` | un nodo di un hub non ha utenti: rimuoverli prima |
| `hub_has_spokes` | rimuovere gli altri nodi prima di lasciare il ruolo di hub o di cambiare la rete |
| `lan_networks_required` | `lan_access` è true con un elenco vuoto, o senza un elenco inviato né salvato |
| `invalid_lan_network` | una voce di `lan_networks` non è una rete o un indirizzo IPv4, oppure ha bit host, come `192.168.1.5/24` |
| `lan_network_not_private` | una voce di `lan_networks` è fuori da `10.0.0.0/8`, `172.16.0.0/12` e `192.168.0.0/16` |
| `lan_network_overlap` | una voce di `lan_networks` si sovrappone alla rete VPN, alla sua metà di collegamento o alla rete del cluster |
| `too_many_lan_networks` | più di 20 voci in `lan_networks` |

Gli errori di `lan_networks` riportano come valore la voce errata. La sovrapposizione viene
verificata solo quando l'accesso risulta attivo: un elenco conservato può sovrapporsi a una
nuova rete VPN o del cluster mentre l'accesso è disattivato, e l'attivazione lo verifica di
nuovo. Anche un ripristino verifica l'elenco salvato rispetto al cluster quando l'accesso è
attivo: in caso di sovrapposizione, l'hub resta arrestato finché non si corregge l'elenco.

Il salvataggio lascia gli utenti connessi quando cambiano solo il resolver o le rotte, per
esempio `expose_samba`. Una modifica delle impostazioni del server lo riavvia e interrompe le
sessioni.

## Riservare un'app agli utenti della VPN

Per chiudere un'app web a Internet e riservarla agli utenti della VPN, incollare la rete VPN,
per esempio `10.8.0.0/24`, in **Consenti l'accesso da** nella rotta HTTP dell'app. Traefik
risponde allora 403 a tutti gli altri. Funziona su ogni nodo dell'hub: il nodo vede l'indirizzo
VPN dell'utente.

## Account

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

I nomi corrispondono a `^[A-Za-z0-9][A-Za-z0-9._-]{0,63}$`, e `server` è riservato. In modalità
password, usare il nome utente del dominio utente: il nome di accesso deve corrispondere al nome
del certificato.

`list-accounts` restituisce, per ogni account, lo stato del certificato, lo stato
dell'autenticatore, lo stato della sessione, l'indicatore di disabilitazione, la data di creazione e
quella dell'ultimo accesso. Restituisce anche `expires_at`, vuoto senza una data di fine, `expired`,
true quando il nodo hub l'ha superata, e i diritti salvati `allow_internet` e `allow_lan`.

- `remove-account` revoca il certificato e chiude la sessione.
- `disable-account` chiude la sessione e rifiuta ogni nuova sessione, in qualsiasi modalità di
  accesso. Il certificato resta valido, quindi `enable-account` ripristina l'accesso con lo stesso
  profilo. Un account disabilitato non può ottenere, confermare o reimpostare un autenticatore, né
  rinnovare il certificato.
- `renew-account` revoca il certificato, ne emette uno nuovo e chiude la sessione. L'autenticatore e
  la cronologia degli accessi restano. Il vecchio profilo smette di funzionare, quindi inviare
  quello nuovo. Usarlo quando si perde un portatile ma l'account deve restare.
- `kill-session` chiude la sessione aperta e dice al client di arrestarsi invece di riconnettersi.
  Anche il token di sessione smette di funzionare, quindi l'utente digita di nuovo la password e il
  codice. Restituisce `no_session` se l'account non è connesso.

Queste quattro azioni falliscono quando la sessione aperta non può essere chiusa: potrebbe essere
ancora aperta. `disable-account` e `renew-account` hanno salvato la loro modifica: eseguire
`kill-session` per riprovare. `remove-account` ha revocato il certificato ma conserva l'account:
eseguirlo di nuovo.

I certificati e la lista di revoca durano 10 anni, la CA 20 anni. La pagina Stato avvisa 90
giorni prima della scadenza della CA.

### Data di fine

Dalla sua data di fine, un account viene rifiutato in qualsiasi modalità di accesso, come un account
disabilitato. Senza data non c'è limite.

```sh
api-cli run module/roadwarrior1/add-account --data '{"name": "john", "expires_at": "2027-01-01T00:00:00Z"}'
api-cli run module/roadwarrior1/set-account-expiry --data '{"name": "john", "expires_at": "2027-07-01T00:00:00Z"}'
api-cli run module/roadwarrior1/set-account-expiry --data '{"name": "john", "expires_at": ""}'
```

- `expires_at` è il primo secondo di rifiuto, in UTC, sull'orologio del nodo hub.
- La pagina Account chiede l'ultimo giorno di accesso, nel fuso orario del browser. Invia la
  mezzanotte con cui termina quel giorno.
- `set-account-expiry` richiede entrambi i campi. Un `expires_at` vuoto rimuove la data. Uno
  mancante è un errore e non modifica nulla.
- Un altro formato di data viene rifiutato con `invalid_expires_at`, una data uguale all'istante
  attuale o passata con `expires_at_past`. Inviare la data già salvata non fa nulla, anche se è
  passata, tranne dopo una sessione che non è stato possibile chiudere, vedere sotto.
- Un account scaduto conserva il certificato e il profilo: una data successiva, o nessuna data,
  permette allo stesso profilo di connettersi di nuovo. Mentre è scaduto è ancora possibile
  abilitarlo, rinnovarlo, configurarne l'autenticatore o scaricarne il profilo.
- `enable-account` non modifica la data. Un account disabilitato e scaduto viene rifiutato come
  disabilitato.

Che cosa succede a una sessione aperta:

- Alla data di fine il server chiude la sessione. Il client sembra connesso per circa un altro
  minuto, ma non passa nulla. Poi riprova e viene rifiutato.
- Una data più vicina, o una prima data, chiude subito la sessione. L'utente si riconnette a mano,
  con la password in modalità password, e riceve il nuovo limite.
- Una data successiva, o nessuna data, mantiene la sessione. Questa si chiude comunque alla vecchia
  data, poi il client ritorna da solo entro circa un minuto.
- Se la sessione non può essere chiusa, `set-account-expiry` fallisce e il suo log lo indica. La
  data è salvata, ma la sessione potrebbe restare aperta. Inviare di nuovo la stessa data per
  riprovare.

Una data di fine modificata a mano in `accounts.json` che il modulo non riesce a leggere fa
rifiutare l'account, con `account_expired` nella cronologia degli accessi. `list-accounts` lo mostra
come scaduto. Impostare una nuova data con `set-account-expiry`.

### Internet e rete locale per account

`allow_internet` permette a un account di andare su Internet attraverso l'hub. `allow_lan` gli
permette di raggiungere le reti dietro l'hub. Entrambi sono attivi per impostazione predefinita.

```sh
api-cli run module/roadwarrior1/add-account --data '{"name": "john", "allow_internet": false}'
api-cli run module/roadwarrior1/set-account-rights --data '{"name": "john", "allow_internet": true, "allow_lan": false}'
```

- `add-account` accetta entrambi i campi come opzione. Un campo mancante concede il diritto.
- `set-account-rights` richiede i tre campi. Un campo mancante è un errore e non modifica nulla. Un
  account sconosciuto fallisce con `account_not_found`.
- Le impostazioni dell'hub restano gli interruttori principali. Un diritto non concede nulla mentre
  `full_tunnel` o `lan_access` è disattivato, ma viene conservato per quando l'impostazione sarà di
  nuovo attiva. `list-accounts` restituisce i diritti salvati in entrambi i casi.

Che cosa comporta una modifica per una sessione aperta:

- Un diritto rimosso chiude subito l'accesso e la sessione di quell'account, anche quando
  l'impostazione dell'hub è disattivata. Gli altri utenti restano connessi. L'utente si riconnette a
  mano, con la password in modalità password.
- Un diritto concesso mantiene la sessione. Funziona alla connessione successiva: l'utente spegne e
  riaccende la VPN.
- Se la sessione non può essere chiusa, `set-account-rights` fallisce e il suo log lo indica. I
  diritti sono salvati. Inviare di nuovo gli stessi valori: chiude la sessione se l'account è ancora
  privo del diritto. Senza un errore di questo tipo, gli stessi valori non chiudono nessuno, e
  riscrivono soltanto i diritti per il server.
- Funziona anche con il server arrestato o ancora in avvio.

Che cosa i diritti non coprono:

- Ogni account raggiunge comunque le app web dei nodi, un Samba DC condiviso sulle sue porte, e
  l'SSH di un nodo che lo apre.
- Il resolver dell'hub risponde comunque a ogni nome, anche a un account senza il diritto Internet.
  Un tunnel DNS resta possibile.
- Un account senza il diritto Internet mantiene la propria connessione Internet. Un
  `redirect-gateway` aggiunto al suo profilo non fa uscire nulla attraverso l'hub.
- Con NetworkManager, quell'utente non ha affatto Internet finché la connessione VPN non viene
  limitata alle sue reti, come su un hub con `full_tunnel` disattivato. Non ci sono fughe di
  traffico. La [guida utente](user-guide.md#linux-con-networkmanager) riporta l'opzione.

Quando qualcosa non va durante un accesso o nel file, l'account riceve meno accesso:

- Se l'hub non riesce a leggere o ad applicare i diritti durante un accesso, l'account raggiunge
  solo i nodi, e il log del server ne indica il motivo.
- Se non riesce a stabilire se l'indirizzo VPN detiene ancora un diritto del suo ultimo utente,
  rifiuta l'accesso con `error` nella cronologia degli accessi.
- Un valore diverso da `true` o `false`, scritto a mano in `accounts.json`, non concede alcun
  diritto, e il modulo lo registra nel log. `set-account-rights` scrive di nuovo un valore pulito.

Il ritorno a una versione senza i diritti li restituisce entrambi a ogni account.

### Profilo

Nella pagina Account, **Scarica profilo** fornisce `NAME@HOST.ovpn`. **Scarica archivio ZIP**
fornisce lo stesso profilo, le chiavi come file separati (`ca.crt`, `NAME.crt`, `NAME.key`,
`tls-crypt.key`) e un secondo profilo, `NAME@HOST-separate-files.ovpn`, che punta a essi. Usare
l'archivio per un client che chiede ogni file separatamente, come le impostazioni di rete di GNOME.

Il profilo contiene la CA, il certificato e la chiave del client, e la chiave tls-crypt. Il server
invia le rotte e le impostazioni DNS a ogni connessione, e chiede il codice dell'autenticatore
quando l'account ne ha uno. Così il profilo continua a funzionare quando un autenticatore viene
configurato in seguito.

In modalità certificato il solo profilo dà accesso. Inviarlo tramite un canale sicuro, insieme alla
[guida utente](user-guide.md).

Dalla riga di comando:

```sh
api-cli run module/roadwarrior1/download-client-config --data '{"name": "john"}'
```

`download-client-config`, `enroll-totp` e `get-login-history` cifrano il loro output quando ricevono
una `public_key`, come quella che invia l'interfaccia. Senza, l'output è in chiaro. Il core lo
conserva in Redis per alcune ore e lo replica su ogni nodo, con la chiave del client, il segreto
TOTP o la cronologia. Usare questa forma solo per la risoluzione dei problemi, come root.

## Autenticatore (TOTP)

In modalità password, un account può anche richiedere un codice di 6 cifre generato da un'app di
autenticazione.

1. Nella pagina Account, scegliere **Configura autenticatore** per l'account, con l'utente
   accanto o al telefono.
2. L'utente inquadra il codice QR con un'app come FreeOTP, Aegis o Google Authenticator, oppure
   digita il segreto.
3. Digitare il codice mostrato dall'app. L'autenticatore è attivo quando il codice viene
   accettato.

Il segreto viene mostrato una sola volta. Una nuova configurazione lo sostituisce, e il segreto
precedente resta attivo finché quello nuovo non viene confermato. **Rimuovi autenticatore** lo
rimuove: l'utente accede allora solo con la password, oppure non può accedere affatto quando
`totp_required` è attivo.

```sh
api-cli run module/roadwarrior1/enroll-totp --data '{"name": "john"}'
api-cli run module/roadwarrior1/confirm-totp --data '{"name": "john", "code": "123456"}'
api-cli run module/roadwarrior1/reset-totp --data '{"name": "john"}'
```

I codici usano SHA-1, 6 cifre e intervalli di 30 secondi, con un intervallo di tolleranza per
lato. Un codice vale una sola volta. Viene consumato solo quando la password è corretta.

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

La richiesta del codice dura 3 minuti e vale una sola volta: un codice errato riporta l'utente
alla password. Il token di sessione copre le rinegoziazioni e le riconnessioni brevi per 12 ore,
quindi all'utente non viene chiesto di nuovo.

## Cronologia degli accessi

La pagina Account mostra la cronologia di ogni account con un filtro per data, e la scarica in
formato JSON, per singolo account o per tutti.

```sh
api-cli run module/roadwarrior1/get-login-history --data '{}'
api-cli run module/roadwarrior1/get-login-history --data '{"name": "john"}'
api-cli run module/roadwarrior1/get-login-history --data '{"name": "john", "from": 1767225600, "to": 1769904000}'
```

Restituisce gli accessi, le disconnessioni e i tentativi rifiutati, dal più recente. Una
disconnessione contiene la durata della sessione e il traffico. Un rifiuto contiene un motivo:
`wrong_password`, `wrong_code`, `challenge_expired`, `code_reused`, `account_disabled`,
`account_expired`, `totp_not_enrolled`, `certificate_mismatch` o `error`.

Tre campi opzionali:

- `from` e `to`: il periodo, in secondi dal 1970. Un evento all'istante `from` viene restituito, un
  evento all'istante `to` no.
- `public_key`: chiave RSA-OAEP SPKI in base64. L'output contiene allora solo `sealed`, con
  `encoding` impostato a `gzip`: la cronologia viene compressa con gzip, poi cifrata.
  [Profilo](#profilo) spiega perché usarla.

| Errore | Significato |
| --- | --- |
| `invalid_period` | `from` non è inferiore a `to` |
| `invalid_public_key` | non è una chiave RSA di almeno 2048 bit |
| `server_not_running` | è stata inviata una chiave mentre il server è arrestato. Senza chiave, l'elenco è vuoto |
| `history_too_large` | il risultato cifrato supera 7.5 MB di gzip: scegliere un periodo più breve |

Nulla viene troncato in silenzio: anche una lettura fallita della cronologia fa fallire l'azione.

Il server conserva un anno di eventi. Su un'istanza molto carica, quando il file supera 32 MB,
restano solo gli ultimi 100000 eventi.

Il pulsante **Scarica la cronologia degli accessi** della pagina Account apre una finestra per
scegliere il periodo, per impostazione predefinita gli ultimi 30 giorni, oggi compreso. Entrambi i
giorni sono inclusi per intero, nel fuso orario del browser. Cancellare una data per lasciare aperto
quel lato. Se il risultato è troppo grande, scegliere un periodo più breve. Il download è cifrato
per il browser, e il file JSON è in chiaro.

### Bloccare gli indirizzi che tentano di indovinare le password

CrowdSec può leggere gli accessi rifiutati dell'hub. Sul nodo dell'hub, installare il modulo
CrowdSec e abilitare la collection `pserranoa/openvpn`. Blocca un indirizzo IPv4 dopo pochi
rifiuti in un breve intervallo di tempo.

Contano solo una password errata, un codice errato e un certificato di un altro utente. Un
account disabilitato o scaduto non conta. Per vedere queste righe:

```sh
journalctl -t ovpn-server -g "TLS Auth Error: ovpn-auth"
```

La collection conta anche i pacchetti inviati senza la chiave del server,
`tls-crypt unwrapping failed`. Il loro indirizzo di origine può essere falsificato, quindi aggiungere i propri indirizzi
fissi all'allowlist di CrowdSec. Gli utenti dietro uno stesso indirizzo pubblico condividono lo
stesso blocco.

## Sessioni

La pagina **Sessioni** elenca le sessioni aperte, si aggiorna ogni 30 secondi e può
disconnetterne una. `get-vpn-status` restituisce se il server è in esecuzione, le sessioni
aperte e la data di scadenza della CA.

## DNS

L'hub esegue un resolver sul primo indirizzo della rete VPN, per esempio `10.8.0.1`. Risponde ai
nomi host delle rotte HTTP di ogni nodo dell'hub con l'indirizzo di quel nodo nella VPN. Inoltra
il realm Samba di ogni controller di dominio condiviso a quel controller. Gli altri nomi vanno
al resolver del nodo hub.

Quindi, quando la VPN è attiva, tutti i siti ospitati su questi nodi si aprono attraverso il tunnel,
compresi i siti pubblici, anche con `full_tunnel` disattivato. È escluso solo l'host del server VPN.
Traefik vede l'indirizzo VPN del client, non il suo indirizzo pubblico. Quando la VPN è inattiva,
gli stessi nomi danno di nuovo il loro indirizzo abituale. Vedere [come funziona](network.md#dns).

Un nodo del cluster che non si è unito all'hub non è in questo elenco. I suoi siti mantengono il
loro indirizzo abituale, spesso quello pubblico, e un'app riservata alla rete VPN lì risponde 403.
Per raggiungerli attraverso la VPN, installare un'istanza su quel nodo e scegliere **Nodo di un
hub**.

Usare un nome dedicato per il server VPN, come `vpn.example.org`. Con `full_tunnel` disattivato,
questo nome non viene mai risolto attraverso la VPN, così un client può sempre riconnettersi. Se è
l'FQDN del nodo, cluster-admin su quel nome resta fuori dal tunnel. Con `full_tunnel` attivo, il
client chiede ogni nome attraverso la VPN, e un profilo creato con questa impostazione risolve il
nome del server prima di connettersi.

Lo split DNS richiede un client OpenVPN 2.6 o più recente. Il server esegue OpenVPN 2.7. I
client più vecchi si connettono comunque ma potrebbero non usare il resolver della VPN.

## Riservare cluster-admin alla VPN

cluster-admin è eseguito sul nodo leader. Attraverso la VPN risponde sull'indirizzo di
collegamento di quel nodo, per esempio `https://10.8.1.2/cluster-admin/` con la rete
`10.8.0.0/24`. La pagina Impostazioni dell'hub mostra questo URL finché il collegamento del
leader è attivo. Mostra invece un avviso quando il leader non è un nodo dell'hub o il suo
collegamento è interrotto. La pagina Nodi e `list-spokes` forniscono l'indirizzo di ogni nodo:
il leader è quello con `"leader": true`.

Per riservare cluster-admin agli utenti della VPN, incollare la rete VPN in **Consenti
l'accesso da** nella rotta HTTP `cluster-admin`. Il browser avvisa per il certificato su
quell'URL: non è emesso per un indirizzo IP.

Quando la VPN è inattiva, cluster-admin risponde allora 403 a tutti. Mantenere l'accesso SSH al
leader. Per riaprirlo, leggere la rotta, svuotare il suo elenco di indirizzi consentiti, e
riscriverla:

```sh
api-cli run module/traefik1/get-route --data '{"instance": "cluster-admin"}' |
  jq '.ip_allowlist = []' |
  api-cli run module/traefik1/set-route --data -
```

Sostituire `traefik1`, in entrambi i punti, con l'istanza Traefik del leader.

## Computer Windows nel dominio

Con `expose_samba` attivo, la VPN apre le porte del controller di dominio, NTP compreso, e il
realm viene risolto attraverso il tunnel.

Un computer già unito al dominio apre la sessione con le credenziali memorizzate, poi l'utente
connette la VPN. Da quel momento Kerberos, le condivisioni e i criteri di gruppo funzionano, i
criteri al loro successivo aggiornamento.

Un accesso di rete prima della sessione, per un nuovo utente o una password scaduta, richiede la VPN
attiva prima che Windows chieda la password. Lo consente solo la modalità `certificate`, con il
profilo avviato dal servizio OpenVPN: per la VPN non c'è alcuna verifica di password o TOTP.

## Backup, ripristino, clonazione e spostamento

Il backup contiene:

- le impostazioni, con l'accesso alle reti dietro l'hub e il relativo elenco, attivo o disattivato
- la PKI con la lista di revoca
- gli account con la data di fine, i diritti, il segreto dell'autenticatore, i codici usati e
  l'indirizzo VPN
- la cronologia degli accessi
- su un nodo di un hub, la chiave e il certificato del collegamento

Un ripristino, una clonazione o uno spostamento eseguono di nuovo `configure-module` con le
impostazioni salvate. Creano il tun, la zona del firewall e, per un hub, la porta pubblica sul nodo
di destinazione. La CA è la stessa, quindi i profili già inviati restano validi. Tornano a
funzionare quando il nome host punta al nuovo nodo. Se l'host è un indirizzo IP che non porta al
nuovo nodo, rimuovere gli account, cambiare l'host, poi creare di nuovo gli account: l'host è
[bloccato](#impostazioni-bloccate) finché esistono account.

Sullo stesso nodo dell'istanza originale, la copia non può usare la stessa porta e la stessa
rete. Resta arrestata e registra il conflitto nel log. Quando l'originale viene rimosso, la
copia si avvia da sola: un ripristino o uno spostamento con "replace" termina in questo modo.
Dopo una semplice clonazione, rimuovere l'originale o modificare le impostazioni della copia.

Il clone di un nodo di un hub non riutilizza l'adesione all'hub del suo originale: unirlo di nuovo.
Dopo la clonazione di un hub, i nodi restano con l'originale: unirli al clone se li si vuole lì. Un
nodo ripristinato prima del suo hub resta arrestato e si avvia quando l'hub viene configurato.

## Disinstallazione

```sh
remove-module --no-preserve roadwarrior1
```

I profili degli utenti di un hub smettono di funzionare.

## Risoluzione dei problemi

Un utente non riesce a connettersi:

- Verificare che la porta UDP sia inoltrata al nodo, e che `host` si risolva nell'indirizzo
  pubblico.
- Leggere il motivo del rifiuto nella cronologia degli accessi dell'account.
- Leggere i log del modulo nell'interfaccia di NS8.
- `TLS handshake failed` nell'app: la rete potrebbe bloccare la VPN, oppure l'app è troppo vecchia
  per **Richiedi lo scambio di chiavi post-quantistico**. [Quella
  sezione](#richiedere-lo-scambio-di-chiavi-post-quantistico) riporta il comando che mostra le app
  rifiutate. Se il comando elenca l'app, l'utente la aggiorna, oppure si disattiva l'interruttore.
  Altrimenti controllare prima la rete e il server.
- `Linux can't add IPv6 to interface tun0` con il comando `openvpn`: IPv6 è disattivato su quel
  sistema e `full_tunnel` è attivo. L'utente aggiunge l'opzione della [guida
  utente](user-guide.md#linux-con-il-comando-openvpn).

Un utente si connette ma non riesce ad aprire un'app:

- Seguire le verifiche della [guida utente](user-guide.md#verificare-la-connessione).
- Su Linux con NetworkManager, verificare che la connessione usi la VPN solo per le sue reti
  quando `full_tunnel` è disattivato, e per tutto il traffico quando è attivo.
- Verificare che la rotta dell'app consenta la rete VPN, o consenta tutti.

Un utente di NetworkManager resta connesso ma qualcosa non funziona. In entrambi i casi l'utente
spegne e riaccende la VPN:

- Il web funziona ma le app aziendali no: la VPN ha perso le rotte dopo una modifica di
  `full_tunnel` o delle reti dietro l'hub, e il traffico esce fuori dalla VPN. Un riavvio dell'hub
  raramente ottiene lo stesso effetto, vedere [Indirizzi VPN
  stabili](network.md#indirizzi-vpn-stabili).
- Non funziona nulla dopo una lunga interruzione dell'hub, nemmeno il web: la VPN è bloccata.
  Succede con un nome host nel profilo.

Un nodo mostra il collegamento interrotto nella pagina Nodi: verificare che l'hub sia in
esecuzione e che la VPN del cluster tra i due nodi funzioni.

cluster-admin risponde 403: la sua rotta consente solo la rete VPN, e ci si trova fuori dalla
VPN oppure la VPN è inattiva. Connettere la VPN, oppure riaprire la rotta via SSH sul leader con
il comando di [Riservare cluster-admin alla VPN](#riservare-cluster-admin-alla-vpn).
