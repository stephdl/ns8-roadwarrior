# Guida utente

[English](../user-guide.md) · [Français](../fr/user-guide.md) · [Español](../es/user-guide.md) · **Italiano** · [Deutsch](../de/user-guide.md)

Questa guida è per chi usa la VPN per raggiungere le app della propria azienda da casa o in
viaggio. L'amministratore fornisce un file `.ovpn`, come `john@vpn.example.org.ovpn`, e
comunica se servono anche la password e un'app di autenticazione. Comunica anche se tutto il
traffico passa dalla VPN.

## Che cosa fa la VPN

```mermaid
flowchart LR
    L["Your computer<br/>or phone"] -- "VPN tunnel" --> C["Company servers<br/>web apps, shares"]
    L -- "as usual, outside the VPN" --> I["Internet, your home network"]
```

Per impostazione predefinita, la VPN trasporta solo il traffico verso i server aziendali. La
navigazione web, la stampante e il resto della rete di casa restano fuori dal tunnel, come senza
la VPN.

L'amministratore può anche far passare tutto il traffico dalla VPN. La navigazione web esce
allora dal server aziendale, e le richieste DNS vanno al resolver aziendale. Il comando
`openvpn` su Linux richiede un'opzione in più per il DNS, vedere sotto. I siti che hanno solo un
indirizzo IPv6 non si aprono, e i siti che hanno entrambi si aprono via IPv4. La stampante e la
rete di casa restano fuori dal tunnel.

L'amministratore può anche tenere il traffico Internet di un utente fuori dalla VPN, anche
quando gli altri lo fanno passare dalla VPN. In questo caso fare come quando passa dalla VPN
solo il traffico aziendale: su Linux con NetworkManager, impostare l'opzione `never-default`
mostrata sotto, altrimenti Internet non funziona finché la VPN è attiva. Se l'amministratore
modifica questo per un utente, la sua VPN si interrompe. Modificare l'opzione, poi riconnettersi.

Quando l'amministratore attiva o disattiva questa impostazione:

- scaricare di nuovo il profilo;
- su Linux con NetworkManager, modificare l'opzione `never-default` come mostrato sotto, poi
  spegnere e riaccendere la VPN. Altrimenti il traffico esce fuori dalla VPN.

Con tutto il traffico nella VPN, non sono stati provati Windows, macOS, telefoni e
tablet. NetworkManager non è stato provato su un vero desktop. Segnalare all'amministratore se un
sito o un'app aziendale non si apre.

L'amministratore può anche aprire alcune reti dell'azienda, come una stampante o un NAS. Se la
rete di casa usa gli stessi indirizzi di una di esse, si raggiunge solo una delle due. Quando
l'amministratore modifica queste reti, su Linux con NetworkManager spegnere e riaccendere la VPN.
Altrimenti il traffico potrebbe in seguito uscire fuori dalla VPN.

Il file `.ovpn` è la chiave dell'utente. Tenerlo riservato, non inviarlo per email a nessuno. Se
si perde il computer che lo contiene, avvisare l'amministratore: lo bloccherà e ne fornirà uno
nuovo.

## Installare il client e importare il file

Usare un client OpenVPN di versione 2.6 o più recente. Una versione precedente si connette, ma
potrebbe non trovare i nomi aziendali.

### Windows

Con **OpenVPN Connect**, da [openvpn.net/client](https://openvpn.net/client/):

1. Installarlo e aprirlo.
2. Scegliere **Import Profile** (Importa profilo), poi **Upload File** (Carica file), e
   selezionare il file `.ovpn`.
3. Fare clic su **Connect** (Connetti).

Oppure con **OpenVPN GUI**, il client della comunità, da
[openvpn.net/community-downloads](https://openvpn.net/community-downloads/):

1. Installarlo. Un'icona con un lucchetto compare nell'area di notifica, accanto all'orologio.
2. Fare clic con il tasto destro sull'icona, scegliere **Importa file**, e selezionare il file
   `.ovpn`. Si può anche copiare il file in `C:\Users\<you>\OpenVPN\config\`.
3. Fare clic con il tasto destro sull'icona, poi **Connetti**. L'icona diventa verde quando la
   VPN è attiva.

### Linux con NetworkManager

La maggior parte dei desktop, come GNOME o KDE, usa NetworkManager. Installare prima il suo
plugin OpenVPN:

```sh
sudo dnf install NetworkManager-openvpn-gnome        # Fedora, Rocky Linux
sudo apt install network-manager-openvpn-gnome       # Debian, Ubuntu
```

Importare il file:

```sh
nmcli connection import type openvpn file john@vpn.example.org.ovpn
```

Se passa dalla VPN solo il traffico aziendale, indicare a NetworkManager di tenere il resto
fuori. Vale anche quando l'amministratore tiene il traffico Internet dell'utente fuori dalla VPN.
Senza questa opzione, tutto viene inviato nella VPN e Internet non funziona più:

```sh
nmcli connection modify "john@vpn.example.org" ipv4.never-default yes ipv6.never-default yes
```

Nelle impostazioni grafiche, la stessa opzione è **Usare questa connessione solo per risorse
nella sua rete**, nelle schede IPv4 e IPv6 della connessione.

Se tutto il traffico passa dalla VPN, non impostare questa opzione. Se era stata impostata in
precedenza, rimuoverla, altrimenti il traffico esce fuori dalla VPN. Quando l'amministratore
disattiva di nuovo il passaggio di tutto il traffico, impostarla di nuovo:

```sh
nmcli connection modify "john@vpn.example.org" ipv4.never-default no ipv6.never-default no
```

Connettersi dal menu di rete del desktop, oppure con:

```sh
nmcli connection up "john@vpn.example.org" --ask
```

Dopo che l'amministratore ha modificato l'impostazione, NetworkManager mostra la VPN come
connessa, ma le app aziendali non si aprono e il traffico esce fuori dalla VPN. Dopo una lunga
interruzione del server VPN, può anche restare connessa senza che nulla funzioni. In entrambi i
casi, spegnere e riaccendere la VPN.

Se le impostazioni di GNOME rifiutano il file, chiedere l'archivio all'amministratore. Contiene
lo stesso profilo con le chiavi come file separati: importare
`john@vpn.example.org-separate-files.ovpn`, dopo averlo estratto.

### Linux con il comando openvpn

Il comando `openvpn` non imposta da solo il DNS aziendale. Usare l'helper systemd-resolved della
propria distribuzione. Su Debian e Ubuntu è incluso nel pacchetto `openvpn-systemd-resolved`:

```sh
sudo openvpn --config john@vpn.example.org.ovpn --script-security 2 \
  --up /etc/openvpn/update-systemd-resolved --down /etc/openvpn/update-systemd-resolved --down-pre
```

Arrestare la VPN con Ctrl+C.

Se tutto il traffico passa dalla VPN, aggiungere anche `--dhcp-option DOMAIN-ROUTE .` al
comando. Senza, systemd-resolved potrebbe ancora interrogare gli altri resolver.

Se IPv6 è disattivato sul sistema Linux, il comando si arresta con `Linux can't add IPv6 to
interface tun0` quando tutto il traffico passa dalla VPN. Aggiungere questa opzione al comando:

```sh
--pull-filter ignore ifconfig-ipv6
```

Rimuovere questa opzione se si riattiva IPv6: con essa, il traffico IPv6 esce fuori dalla VPN.

Dopo una lunga interruzione del server VPN, il comando si riconnette da solo. Con tutto il
traffico nella VPN, serve un profilo scaricato dopo che l'amministratore ha attivato l'opzione.

### macOS

Con **Tunnelblick**, da [tunnelblick.net](https://tunnelblick.net/):

1. Installarlo.
2. Fare doppio clic sul file `.ovpn`. Tunnelblick chiede di installare la configurazione.
   Scegliere **Solo io**.
3. Fare clic sull'icona di Tunnelblick nella barra dei menu, poi **Connetti
   john@vpn.example.org**.

Oppure con **OpenVPN Connect**, da [openvpn.net/client](https://openvpn.net/client/), come su
Windows.

### Telefoni e tablet

Installare **OpenVPN Connect** da App Store o Google Play. Inviare il file `.ovpn` al telefono in
modo sicuro, poi aprirlo con OpenVPN Connect, oppure importarlo dall'app con **Upload File**.

## Accedere

Con il solo certificato, il client si connette subito.

Con una password, il client chiede il nome utente e la password dell'account aziendale. Usare il
nome utente, come `john`, non l'indirizzo email.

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

Quando l'account ha un autenticatore, una seconda finestra chiede **Authenticator code** (codice
dell'autenticatore). Aprire l'app di autenticazione e digitare le 6 cifre mostrate per la VPN.
Ci sono 3 minuti a disposizione. Un codice errato riporta alla password.

Non aggiungere il codice dopo la password: il client lo chiede in una finestra propria.

Una volta connessi, una breve interruzione di rete non comporta una nuova richiesta, per 12 ore.

Per configurare l'app di autenticazione, l'amministratore mostra un codice QR sul proprio
schermo. Inquadrarlo con un'app come FreeOTP, Aegis o Google Authenticator, poi leggergli il
codice che mostra.

## Verificare la connessione

Una volta connessi, aprire un'app aziendale nel browser, con il suo indirizzo abituale. Se si
apre, la VPN funziona.

Se non si apre, verificare che il suo nome passi dalla VPN. Sostituire `app.example.org` con
l'indirizzo dell'app:

```sh
nslookup app.example.org            # Windows, macOS
resolvectl query app.example.org    # Linux
```

La risposta deve essere un indirizzo privato, come `10.8.1.2`. Un indirizzo pubblico significa
che il computer non usa il DNS della VPN. In tal caso:

1. Disconnettersi e riconnettersi.
2. Svuotare la cache DNS: `ipconfig /flushdns` su Windows, `resolvectl flush-caches` su Linux,
   `sudo dscacheutil -flushcache` su macOS.
3. Verificare che il browser non usi un proprio DNS sicuro, spesso nelle impostazioni della
   privacy.
4. Su Linux, verificare di usare NetworkManager o l'helper systemd-resolved, come sopra.

## Quando non funziona

| Cosa si vede | Cosa fare |
| --- | --- |
| Il client non si connette mai, continua a riprovare | Controllare la connessione Internet. La rete potrebbe bloccare UDP: provarne un'altra, o avvisare l'amministratore |
| Authentication failed | Controllare nome utente e password. L'account potrebbe essere disabilitato o scaduto: chiedere all'amministratore |
| Il codice viene rifiutato | Controllare l'ora del telefono: deve essere esatta. Usare un nuovo codice, ognuno vale una sola volta |
| Connesso, ma senza Internet | Su Linux, se passa dalla VPN solo il traffico aziendale, o il proprio traffico Internet ne resta fuori, impostare l'opzione di NetworkManager indicata sopra |
| Connesso, ma il traffico esce fuori dalla VPN | Su Linux, se tutto il traffico passa dalla VPN, rimuovere l'opzione di NetworkManager indicata sopra |
| Dopo una modifica dell'impostazione, il web funziona ma le app aziendali non si aprono | Il traffico esce fuori dalla VPN. Spegnere e riaccendere la VPN |
| Una stampante o un NAS aziendale non risponde | La rete di casa potrebbe usare gli stessi indirizzi. Avvisare l'amministratore |
| Dopo un'interruzione, non funziona nulla | Spegnere e riaccendere la VPN. Con tutto il traffico nella VPN, scaricare di nuovo il profilo |
| `Linux can't add IPv6 to interface tun0` | IPv6 è disattivato sul sistema: aggiungere l'opzione del comando openvpn indicata sopra |
| `TLS handshake failed` | La rete potrebbe bloccare la VPN, oppure il server non risponde: provare un'altra rete. Se continua a fallire, l'app VPN potrebbe essere troppo vecchia per questa VPN: aggiornarla. Altrimenti chiedere all'amministratore |
| Connesso, ma l'app non si apre | Seguire le verifiche indicate sopra |

Comunicare all'amministratore l'ora del problema: ne vede il motivo nella cronologia degli
accessi.
