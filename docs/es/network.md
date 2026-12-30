# Cómo funciona la red

[English](../network.md) · [Français](../fr/network.md) · **Español** · [Italiano](../it/network.md) · [Deutsch](../de/network.md)

Esta página es para los desarrolladores del módulo. Para gestionar la VPN, lea la [guía del administrador](admin-guide.md).

Explica el recorrido de un cliente VPN, desde Internet hasta las aplicaciones web del nodo y hasta los demás nodos del clúster.

Una instancia es un hub, que es el valor predeterminado, o un nodo de un hub, un spoke. Un hub sin nodos sirve las aplicaciones de su propio nodo. Véase [Un hub y sus nodos](#un-hub-y-sus-nodos) para los demás nodos.

## Las piezas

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

El módulo se ejecuta en modo rootless, por lo que no puede crear dispositivos de red ni reglas de cortafuegos en el nodo. En su lugar, se lo pide al core:

- `add_tun` crea el dispositivo tun del spoke con su dirección en el enlace, por ejemplo `10.8.1.2/23`.
- `add_custom_zone` pone el tun en su propia zona de firewalld. Esa zona abre solo los puertos que necesitan los clientes.
- `add_public_service` abre el puerto UDP de la instancia en el lado público.

El servidor de usuarios, el servidor de enlace y el resolutor se ejecutan en un espacio de nombres de red privado, propiedad del módulo. Allí crean sus propios dispositivos tun y reenvían el tráfico entre ellos. El spoke se ejecuta con la red del host y recibe su tun del core. No configura direcciones ni rutas por sí mismo (`ifconfig-noexec`, `route-noexec`).

## Un inicio de sesión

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

En el modo de certificado se omiten los pasos de la contraseña y del código: el certificado por sí solo da acceso.

El estado del desafío dura 3 minutos y sirve una sola vez.

`ovpn-connect` se ejecuta en cada sesión nueva, en los dos modos. Para una cuenta con fecha de fin, escribe `session-timeout` en las opciones de la sesión en el servidor: los segundos restantes, como máximo
2147483647. El servidor cierra la sesión al terminar. Un valor de 0 o menor, o superior a ese tope, abriría la sesión sin límite, por lo que en su lugar se rechaza una cuenta a la que no le queda tiempo.

`session-timeout` no se envía al cliente. El número cambia en cada inicio de sesión, y un cliente que recibe opciones distintas cierra y vuelve a abrir su tun al reconectarse: NetworkManager pierde entonces sus rutas. Por eso el cliente solo se entera del final cuando vence su ping, alrededor de un minuto después. Lo intenta de nuevo y es rechazado.

El token de sesión también se comprueba frente a la fecha de fin: una reconexión o una renegociación posterior al final se rechaza, con `account_expired` en el historial de inicios de sesión.

Las fechas de fin están en `/run/ovpn/expiry.json`. Si falta el archivo, significa que no hay fecha. Un archivo que el servidor no puede leer, o un valor que no es un número entero para esta cuenta, rechaza el inicio de sesión con `error`: un fallo no debe permitir que entre sin límite una cuenta caducada. Un valor incorrecto no afecta a las demás cuentas.

### El intercambio de claves

El túnel de usuario usa el mejor intercambio de claves que conocen ambos lados. Con un cliente reciente es `X25519MLKEM768`. Un cliente más antiguo usa `X25519`, o TLS 1.2.

Con **Exigir intercambio de claves poscuántico** activado, el servidor de usuarios recibe la línea `tls-groups X25519MLKEM768`. Un cliente que no lo tiene falla en la negociación TLS: `no suitable key share` para X25519, `no shared cipher` para TLS 1.2. Con el interruptor desactivado, la línea no está. El enlace entre los nodos la tiene siempre.

## Adónde pueden ir los paquetes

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

De forma predeterminada, un cliente accede a los servicios de los nodos que se unieron al hub, y a nada más. Su ruta predeterminada permanece en su propia red, así que su tráfico de Internet no entra en la VPN. `full_tunnel` abre Internet, y `lan_access` con una red en `lan_networks` abre la LAN.

La zona del nodo nunca reenvía, y un módulo rootless no puede añadir una directiva de firewalld. Por eso a Internet y a la LAN se llega desde el pod del hub: enmascara a los usuarios detrás de la dirección del nodo del hub, sin firewalld.

La salida rechaza las direcciones del nodo del hub, leídas en cada arranque, cada guardado y cada evento: una dirección añadida más tarde solo se rechaza a partir de entonces, y un guardado de la configuración la aplica de inmediato. La puerta de enlace y los vecinos del nodo solo se rechazan cuando están en una red privada.

El SSH de un nodo se rechaza desde la VPN de forma predeterminada. Un DC Samba compartido recibe una ruta hacia su dirección, que a menudo es la dirección LAN del nodo. El SSH hacia esa dirección entra entonces en la VPN y falla, mientras que el SSH hacia la dirección pública sigue funcionando. "Abrir SSH a la VPN", que se define en cada nodo, acepta SSH de los usuarios de la VPN. No abre el SSH en la dirección de un DC que el pod del hub tiene como propia, véase [Un DC Samba en una dirección del nodo del hub](#un-dc-samba-en-una-dirección-del-nodo-del-hub). El módulo busca el puerto de sshd entre los puertos que abre el cortafuegos del nodo: conserva los que responden con un saludo SSH, y 22/tcp si ninguno lo hace. Un puerto cambiado más tarde se aplica en el siguiente guardado de la configuración.

### Un DC Samba en una dirección del nodo del hub

El pod del hub se ejecuta con pasta, que copia en el pod todas las direcciones de la tarjeta principal del nodo. Un DC en una de estas direcciones, la principal o una segunda, es entonces local para el pod: el pod toma su tráfico como propio y nunca lo pasa al nodo. Un DC en otra tarjeta, o en otro nodo, no está en el pod y sigue su ruta de enlace. Su dirección abre lo que abre la zona del nodo: los puertos de Samba, 80 y 443 con cluster-admin, 53, y SSH con "Abrir SSH a la VPN". 9090 y 9100 permanecen cerrados.

`ovpn-firewall` localiza los DC locales: las direcciones de `S2S_ROUTES` que `ip -4 addr` muestra en el pod. Para cada una añade reglas ip, para que el usuario llegue al DC a través del enlace:

| Pref | Regla | Función |
| --- | --- | --- |
| 50 | hacia el DC, desde `tunrw`: tabla `main`, solo una ruta /32 | el usuario va al enlace |
| 51 | lo mismo desde `lo` | el resolutor del pod y la comprobación de origen de las respuestas |
| 52 | hacia el DC, desde `tunrw`: inalcanzable | sin ruta de enlace no hay salida |
| 100 | tabla `local`, trasladada desde pref 0 | las reglas anteriores deben ir primero |

Sin ningún DC de este tipo, el pod conserva las reglas predeterminadas 0, 32766 y 32767.

La cadena forward filtra este DC antes de la regla que acepta el enlace. Hacia el enlace acepta los puertos de Samba del módulo, `FW_DC_TCP_PORTS` y `FW_DC_UDP_PORTS` en `firewall.env`, y el ping. Rechaza el resto: SSH, cluster-admin en 80 y 443, 9090, 9100. El DC ve la dirección VPN del usuario, porque el enmascaramiento omite el enlace. Las reglas del DC van antes de la cadena `exit`, por lo que `node_addrs` nunca captura al DC.

Un fallo deja el DC cerrado, nunca abierto:

- Las reglas se abren en este orden: filtro, 52, 100, eliminar 0, 51, 50. Se cierran en el orden 50, 51, 52, y después pref 0 vuelve antes de que se quite 100.
- Si fallan las reglas base, no cambia ninguna regla ip. Si falla un comando `ip`, el script anota una línea en el registro y termina con 0: la VPN arranca sin este DC.
- Mientras el servidor de enlace está caído, el DC es inalcanzable.

Las reglas siguen al DC en cada arranque, guardado y evento, y un `tunrw` nuevo las vuelve a tomar. Una regla que ya es correcta nunca se elimina, así que las conexiones abiertas se mantienen. El servidor de usuarios y el servidor de enlace ejecutan el script al mismo tiempo al arrancar el pod: un bloqueo en `/etc/openvpn/run` hace que se esperen el uno al otro.

### Todo el tráfico a través del hub

Con `full_tunnel` activado, el hook `client-connect` envía estas líneas a todas las sesiones de una cuenta con el permiso de Internet:

```
redirect-gateway def1 ipv6
ifconfig-ipv6 fdc8:5e1b:7d30::2/64 fdc8:5e1b:7d30::1
block-ipv6
```

El hub solo enruta IPv4. Estas líneas envían al túnel también el tráfico IPv6 del cliente, donde el cliente lo descarta, así que no sale fuera de la VPN. La dirección IPv6 es la misma dirección privada para todos los clientes: solo sirve para sostener las rutas, nunca se enruta nada hacia ella, y el servidor no tiene un grupo de direcciones IPv6. Un nombre con una dirección IPv4 y otra IPv6 se abre por IPv4: el origen de la ruta IPv6 sería la dirección privada del túnel, por lo que el resolutor del sistema pone IPv4 primero.

Qué ocurre con un paquete IPv6:

- OpenVPN 2.5 a 2.7: entra en el túnel y el cliente lo descarta de inmediato.
- OpenVPN 2.4 no conoce `block-ipv6`: el paquete llega al hub, que lo descarta. El cliente espera y no hay fugas.
- Un cliente Linux con IPv6 desactivado rechaza la sesión: `Linux can't add IPv6 to interface tun0`. El hub no puede detectarlo. El usuario añade `--pull-filter ignore ifconfig-ipv6`, y lo quita si se vuelve a activar IPv6: sin la dirección del túnel, el cliente no crea ninguna ruta IPv6 e IPv6 sale fuera del túnel.
- NetworkManager: también se descarta, y se conecta con IPv6 desactivado. Probado en un contenedor, no en un escritorio real.

Un cliente Windows recibe además `block-outside-dns`, para que Windows no pueda consultar sus otros resolutores. El hook lee la plataforma que envía el cliente, `IV_PLAT`. Solo `win` recibe la opción: los demás sistemas registran un error de opción. Un cliente que no envía ninguna plataforma no la recibe y puede tener fugas de DNS. El hook anota una línea con el nombre de la cuenta.

`get-configuration` devuelve `exit_state`, véanse sus valores en la [guía del administrador](admin-guide.md#todo-el-tráfico-a-través-del-hub). Lee `ovpn-firewall status` en el servidor de usuarios, que no cambia ninguna regla. Imprime una línea JSON, como `{"exit": "open", "lan": "closed"}`. `exit` es `open` cuando está cargada la regla con el contador `exit_accepted`, y `lan` cuando lo está la regla con `lan_accepted`. Ambos son `unknown` cuando no se pueden leer las reglas.

### Redes situadas detrás del hub

La [guía del administrador](admin-guide.md#redes-situadas-detrás-del-hub) explica los ajustes. Esta parte explica las reglas.

La cadena forward del pod del hub filtra [un DC en una dirección del nodo del hub](#un-dc-samba-en-una-dirección-del-nodo-del-hub) y después acepta el tráfico del enlace. Después salta a la cadena `exit`, en este orden:

1. Respuestas a los usuarios. Descartar las que vienen de `node_addrs` y de la VPN del clúster. Aceptar las que van desde una red listada hacia una dirección de `lan_users`. Con `full_tunnel` activado, aceptar desde cualquier dirección fuera de los rangos privados y especiales hacia una dirección de `internet_users`. Así, un dispositivo de una red eliminada que sigue enviando se descarta al recargar: su entrada conntrack no lo mantiene abierto.
2. Direcciones de `node_addrs`: rechazar.
3. La VPN del clúster: rechazar.
4. Desde una dirección de `lan_users` en la red VPN hacia una red de `lan_networks`, sin dirigirse a los túneles: aceptar, contador `lan_accepted`. Solo con una lista y el acceso activado.
5. Rangos privados y especiales: rechazar.
6. El resto, Internet, desde una dirección de `internet_users` en la red VPN: aceptar, contador `exit_accepted`. Solo con `full_tunnel` activado.

La política descarta lo que queda. Así, con solo la LAN, Internet se descarta.

`node_addrs` contiene las direcciones del nodo del hub, más las direcciones de cada nodo del hub y de cada DC Samba compartido que estén dentro de una red listada. Una dirección pública de un nodo sigue siendo accesible a través de la salida a Internet.

Los recorridos en el pod:

| Destino | Ruta en el pod | Resultado |
| --- | --- | --- |
| Un dispositivo de la LAN principal | ruta conectada en la interfaz del pod | aceptado, enmascarado, pasta abre la conexión desde el nodo |
| Un dispositivo detrás de una segunda tarjeta | ruta predeterminada del pod | aceptado, el nodo elige la tarjeta, el dispositivo ve la dirección del nodo en esa tarjeta |
| Un DC de un nodo, en una LAN listada | su /32 en el enlace tiene prioridad sobre la ruta de la LAN | aceptado por la regla del enlace, el DC ve la dirección VPN |
| El mismo DC, con el enlace caído | la ruta de la LAN | rechazado, está en `node_addrs` |
| Un DC del nodo del hub, con el enlace caído | pref 52 | inalcanzable |
| SSH o 9100 de un nodo, a través de su dirección LAN | la ruta de la LAN | rechazado, está en `node_addrs` |

#### Cuando las reglas no se cargan

Las cadenas `exit` y `exit_nat` se cargan en una sola transacción, cuando `full_tunnel` está activado o la lista no está vacía.

- Si falla, `exit` se vacía: la LAN e Internet se cierran, los nodos permanecen abiertos a través del enlace.
- Si fallan las reglas base, `exit` también se vacía, y los nodos conservan las reglas forward cargadas antes. `configure-module` falla con un error en el registro. Los eventos y `add-spoke` solo lo anotan en el registro.
- Una recarga también puede fallar antes de que cambie ninguna regla: falla `podman exec`, falta `s2s.env` o falla el vaciado. En ese caso, las reglas antiguas pueden seguir cargadas, por lo que una red eliminada puede seguir abierta. El error lo indica, con el estado cargado cuando el hub puede leerlo. `lan_state` y `exit_state` también lo muestran, véase [Estado de la LAN](admin-guide.md#estado-de-la-lan).

#### Rutas enviadas a los usuarios

El hook `client-connect` envía una ruta por cada red listada a una cuenta con el permiso de LAN, con `full_tunnel` activado o desactivado. Omite una ruta que cortaría la VPN o que alejaría al usuario de su propia LAN, y la anota con el nombre de la cuenta:

- Una red que contenga `trusted_ip`, la dirección desde la que se conecta el usuario.
- Cuando `trusted_ip` es privada y la sesión no tiene túnel completo, una red que contenga una dirección de `hub_addresses` en `push.json`: la dirección principal del nodo, y el nombre de host si es una dirección. De lo contrario, la ruta hacia el servidor entraría en el túnel y la VPN se detendría. Con un túnel completo, el cliente conserva una ruta de host hacia su servidor.
- El /32 de un DC en `hub_addresses` cuando `trusted_ip` es privada: el usuario está en la oficina, y el DC es además el servidor. Esto se cumple también con un túnel completo: el /32 enviado es igual a la ruta de host del cliente hacia su servidor, y prevalece. El usuario accede entonces al DC por la LAN. Samba solo acepta una dirección privada, así que un usuario en Internet nunca lo usa como dirección del servidor.

El hook lee el túnel completo de la sesión, no el del hub: una cuenta sin el permiso de Internet no tiene ruta de host hacia su servidor.

Las rutas se envían incluso mientras la LAN está cerrada: un cambio de las opciones enviadas hace que NetworkManager descarte sus rutas en la siguiente reconexión.

#### Cambios de la lista

La lista no está en `server.env`: un cambio reescribe `push.json` y `firewall.env` y después recarga las reglas, sin reinicio. Una red eliminada se cierra antes de que termine la acción. Una ruta nueva llega en la siguiente conexión.

Con `lan_access` desactivado, la lista permanece guardada, pero el módulo la lee mediante una sola función que entonces da una lista vacía. `push.json` y `firewall.env` son los de una lista vacía, byte por byte: ninguna ruta, ninguna regla, y ningún nodo puede mantener cerrada la LAN. Los contenedores y sus scripts no conocen el ajuste.

#### Direcciones de los nodos

Cada instancia publica `OVPN_NODE_ADDRS` en su entorno: todas las direcciones IPv4 de su máquina. Un hub también lo hace: puede haber sido un nodo de otro hub, que lo mantiene en su lista hasta `remove-spoke`. Si no se pueden leer las direcciones, se conserva el último valor.

Una instancia publica al arrancar sus unidades, en cada guardado, en `request-spoke-certificate`, después de una restauración, una clonación o un traslado, en la actualización, y cuando un hub publica `hub-changed`. Así, un guardado del hub refresca todos sus nodos.

El core copia el entorno a Redis solo cuando termina una acción, por lo que la instancia escribe además la clave en el Redis del líder de inmediato y después publica `spoke-changed`. No hace nada cuando el valor no ha cambiado y el último intento se envió. La conexión con el líder se abandona a los 2 segundos, sin reintentos: una unidad arranca incluso cuando el líder está apagado. Un intento fallido deja `node-addrs-pending` en el directorio de estado, y el siguiente arranque, guardado o evento vuelve a enviar el valor.

Mientras un nodo del hub no haya publicado nada, el hub mantiene cerrada toda la LAN y lo nombra en `lan_blocked_by`. La salida a Internet y los nodos permanecen abiertos. Un nodo cuya instancia abandonó el clúster no cuenta. Durante un traslado, la original y la copia comparten el uuid: el hub rechaza las direcciones de ambas. Una dirección añadida más tarde a un nodo está abierta hasta su siguiente refresco.

### Permisos de cada cuenta

Cada cuenta tiene un permiso de Internet y un permiso de LAN. El módulo los escribe en `/run/ovpn/rights.json`, en cada arranque y en cada cambio de una cuenta: `{"alice": {"allow_internet": true, "allow_lan": false}}`. Figuran todas las cuentas, con ambas claves. `accounts.json` solo conserva `false`: una cuenta sin clave tiene ambos permisos.

La tabla `inet roadwarrior` contiene dos conjuntos de direcciones VPN, `internet_users` y `lan_users`. Las [reglas de salida](#redes-situadas-detrás-del-hub) aceptan a un usuario, y las respuestas a ese usuario, solo si la dirección está en el conjunto del permiso. Las opciones enviadas son una comodidad; los conjuntos son la protección: una cuenta sin el permiso de Internet no consigue sacar nada con `redirect-gateway` en su perfil, y una sin el permiso de LAN no obtiene respuesta de la LAN con la ruta añadida a mano.

Los conjuntos solo siguen a los permisos, no a la configuración del hub: una LAN abierta más tarde funciona para las sesiones abiertas. Las reglas del enlace y las del DC van antes de la salida y no leen los conjuntos.

Los hooks:

- `client-connect`, `ovpn-connect`, se ejecuta antes de las opciones enviadas. En una sola transacción de nft saca la dirección VPN de ambos conjuntos y después la añade a los conjuntos de los permisos, así que una dirección nunca conserva un permiso de su último usuario. Solo un `true` claro en `rights.json` concede un permiso: un archivo ausente o dañado, una cuenta que no figura en él u otro valor no conceden ninguno, y se anota una línea en el registro. Si nft falla, la sesión tampoco recibe el permiso en las opciones enviadas. El hook lee entonces los conjuntos: si la dirección sigue en alguno, o no se pueden leer los conjuntos, rechaza el inicio de sesión con `error`. En caso contrario, la sesión solo accede a los nodos.
- `client-disconnect`, `ovpn-disconnect`, saca la dirección de ambos conjuntos y después registra el cierre de sesión. Lo registra incluso cuando falla nft, y anota el fallo. También se ejecuta después de un inicio de sesión rechazado.
- OpenVPN ejecuta los hooks sin `PATH`: llaman a `/usr/sbin/nft`.

En un segundo inicio de sesión de la misma cuenta, o en un reinicio suave del cliente, OpenVPN ejecuta el hook de conexión de la sesión nueva solo después de que termine el hook de desconexión de la antigua. Así, la sesión antigua nunca elimina la dirección de la nueva.

`ovpn-firewall start` vacía los conjuntos, en la transacción de las reglas base. Solo lo ejecuta el servidor de usuarios, cuando arranca, antes de que exista su túnel: no hay ninguna sesión abierta, y una caída del servidor deja direcciones que ningún hook de desconexión eliminó. Un `ovpn-firewall` sin argumentos, ejecutado por el servidor de enlace, un guardado o un evento, conserva los conjuntos y por tanto los permisos de las sesiones abiertas.

`set-account-rights` escribe los archivos y después ejecuta `ovpn-mgmt enforce NAME` en el servidor de usuarios, que compara los conjuntos con `rights.json` para cada sesión abierta de la cuenta:

- Una dirección que está en el conjunto de un permiso que la cuenta ha perdido sale primero de ese conjunto, y después se cierran todas las sesiones de la cuenta, como con `disable-account`. Así, el acceso se cierra de inmediato, aunque el cliente ignore la orden de cierre.
- `enforce` solo saca una dirección de un conjunto, nunca la añade: la dirección puede pertenecer ya a otra cuenta. Un permiso concedido no hace nada hasta el siguiente inicio de sesión.
- Si no se pueden leer los conjuntos, las sesiones se cierran cuando a la cuenta le falta un permiso.
- Una eliminación o un cierre fallidos hacen fallar la acción. No tener ninguna sesión abierta no es un error, y tampoco lo es un servidor que todavía no responde en su socket de gestión: entonces no hay ninguna sesión abierta.

Tras un cierre fallido, la dirección ya está fuera de los conjuntos, por lo que un `enforce` simple no encontraría nada que hacer. `set-account-rights` mantiene la cuenta en `rights-kill-pending.json` en el directorio de estado, y la siguiente llamada ejecuta `ovpn-mgmt enforce NAME --retry`: cierra las sesiones si a la cuenta le sigue faltando un permiso. Una llamada que tiene éxito, o que encuentra el servidor detenido, saca la cuenta de la lista. Sin ningún cierre pendiente, una llamada no cierra la sesión de nadie cuando ningún conjunto contiene una dirección que no debería.

### Reconexión después de una interrupción

Un cliente conserva su tun durante una reconexión (`persist-tun`). Con todo el tráfico dentro del túnel, una nueva consulta DNS para el nombre de host del servidor entraría en el túnel muerto, y el cliente nunca volvería. Por eso, con `full_tunnel` activado, el perfil contiene además `preresolve`: el cliente resuelve el nombre de host antes de conectarse y conserva esa dirección. La línea está en el perfil único y en los dos perfiles del zip. Un perfil creado mientras `full_tunnel` estaba desactivado no la tiene: necesita una nueva descarga.

`preresolve` se omite con `full_tunnel` desactivado, así que el cliente sigue a un hub que recibe una dirección nueva. Con `preresolve`, hay que reiniciar un cliente a mano después de un cambio así.

NetworkManager ignora `preresolve`. Con un nombre de host en el perfil, puede quedarse bloqueado después de una interrupción prolongada: desactive y vuelva a activar la VPN.

### Direcciones VPN estables

El servidor de usuarios guarda la dirección VPN de cada cuenta en `/etc/openvpn/ipp.txt`, cada 30 segundos y cuando se detiene, con `full_tunnel` activado o desactivado. Una cuenta recibe la misma dirección después de un reinicio del hub. NetworkManager pierde sus rutas del túnel cuando una reconexión trae otra dirección, y entonces envía el tráfico fuera del túnel.

El archivo no puede ayudar a una sesión de NetworkManager que está abierta mientras cambia `full_tunnel`: las opciones enviadas cambian, y pierde sus rutas de la misma forma hasta que el usuario desactiva y vuelve a activar la VPN.

OpenVPN trata el archivo como una sugerencia:

- Una dirección asignada por primera vez en los últimos 30 segundos antes de una caída puede perderse.
- Otra cuenta que se conecta primero toma una dirección libre, no una conocida.
- Cuando todas las direcciones son conocidas, se vuelve a asignar la que se liberó primero. Use una red más grande que el número de cuentas.
- Una cuenta eliminada conserva su línea hasta que se necesita la dirección.
- Las líneas que quedan fuera de una red nueva se ignoran.

El archivo está en el volumen del servidor, por lo que se conserva tras un reinicio o una actualización, y se incluye en una copia de seguridad, una clonación y un traslado. Ningún permiso ni filtro puede depender de él: los hooks reciben la dirección real de la sesión.

## Reservar una aplicación para los clientes VPN

El hub no hace NAT hacia los nodos y Traefik se ejecuta en la red del host, por lo que ve la dirección VPN real del cliente, por ejemplo `10.8.0.2`. Una ruta HTTP con "Restrict access from" (restringir el acceso desde) definido con la red VPN acepta entonces solo a los clientes VPN.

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

Para que esto funcione, el cliente debe llegar a la aplicación a través de la VPN. De eso se encarga el DNS que se describe a continuación.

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

Los nombres de las rutas HTTP y el FQDN del nodo del hub se resuelven a la dirección del spoke del nodo que los sirve. Su tráfico entra en la VPN y Traefik ve `10.8.0.x`. Sin el resolutor de la VPN, el mismo nombre da la dirección pública: el tráfico va por fuera del túnel y una aplicación reservada para la VPN responde 403.

El servidor envía el resolutor de varias formas, para que cada cliente encuentre una que conozca:

- `dhcp-option DNS 10.8.0.1`, para todos los clientes;
- `dhcp-option DOMAIN <domain>`, para que NetworkManager y Windows envíen esos dominios al resolutor de la VPN;
- `dns server 0 address` y `resolve-domains`, el DNS dividido de los clientes OpenVPN 2.6. `resolve-domains` se omite cuando `full_tunnel` está activado, por lo que estos clientes envían todos los nombres al resolutor de la VPN;
- `dns search-domains`: un cliente OpenVPN 2.7 descarta las líneas `dhcp-option DOMAIN` cuando recibe opciones `dns`, y las reconstruye a partir de esta lista para NetworkManager.

OpenVPN descarta una línea de opción de más de 256 caracteres, por lo que `resolve-domains` y `search-domains` se reparten en varias líneas. El cliente las reúne.

Los dominios son los dominios padre de los nombres de las rutas y del FQDN del nodo, más el dominio Kerberos (realm) de Samba cuando el servidor de archivos está abierto. Cuando el nombre de host de la VPN comparte uno de estos dominios, se envían los nombres de host completos en lugar del dominio.

El nombre de host del servidor VPN se omite a propósito. De lo contrario, un cliente que conserva el resolutor de la VPN durante una reconexión buscaría el servidor dentro del túnel. Esto no se cumple cuando `full_tunnel` está activado: en ese caso, el cliente consulta todos los nombres a través de la VPN, incluido el del servidor.

Cuando se añade o se elimina una ruta HTTP, el evento `hosts-changed` reescribe la lista de dnsmasq. El hook `client-connect` del servidor envía las rutas y los dominios, que se vuelven a leer en cada sesión: un dominio nuevo llega a un cliente en su siguiente conexión, sin reiniciar el servidor.

## Clientes Windows en el dominio

Véase [Equipos Windows en el dominio](admin-guide.md#equipos-windows-en-el-dominio) en la guía del administrador.

## Usar la VPN

El perfil no contiene ningún ajuste DNS: el servidor lo envía en cada conexión. NetworkManager, OpenVPN Connect, OpenVPN GUI en Windows y Tunnelblick lo aplican por sí solos. El comando `openvpn` en Linux necesita un script auxiliar, véase la [guía del usuario](user-guide.md#linux-con-el-comando-openvpn).

La guía del usuario también explica cómo [comprobar el nombre de una aplicación](user-guide.md#comprobar-la-conexión). Para ir más allá, desde el cliente conectado, con el nodo del hub en `10.8.1.2`:

1. Los paquetes pasan por el túnel.

       ip route get 10.8.1.2                 # Linux: dev tun0
       route print                           # Windows: 10.8.1.0 on the VPN adapter

2. Traefik ve la dirección VPN. Una aplicación con "Restrict access from" definido con la red VPN se abre con la VPN, y responde 403 sin ella.

## Un hub y sus nodos

El hub es la instancia a la que se conectan los usuarios, con un solo perfil. Cada uno de los demás nodos que sirven aplicaciones ejecuta una instancia con el rol "nodo de un hub", un spoke. El spoke no tiene usuarios ni puerto público: se une al hub a través de la VPN del clúster. Los usuarios del hub acceden entonces a las aplicaciones y al DC Samba de todos los spokes.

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

El core nunca reenvía tráfico entre dos zonas de un nodo. Por eso el hub ejecuta sus dos túneles en un espacio de nombres de red privado, propiedad del módulo, y reenvía allí con sus propias reglas nft. El cortafuegos del nodo no interviene. Las reglas permiten que un usuario abra una conexión con un nodo, y nada más salvo que `full_tunnel` o `lan_access` estén activados: los usuarios nunca se alcanzan entre sí, y un nodo nunca abre una conexión hacia un usuario.

El hub no hace NAT hacia los nodos. Cada nodo ve la dirección VPN real del cliente, por ejemplo `10.8.0.5`, y una ruta HTTP de cualquier nodo filtra con "Restrict access from" definido con la red VPN. El tun del spoke toma el prefijo de ambas redes, aquí `/23`, por lo que las respuestas vuelven al túnel sin ninguna ruta adicional.

El hub ejecuta además un spoke para su propio nodo: desde el espacio de nombres privado, a las aplicaciones del nodo se accede como a las de los demás.

### Direcciones

El enlace toma la red contigua a la red VPN, en la misma superred. Con `10.8.0.0/24`:

| Dirección | Función |
|---|---|
| `10.8.0.1` | servidor de usuarios y resolutor del hub |
| `10.8.0.2` en adelante | usuarios |
| `10.8.1.1` | servidor de enlace del hub |
| `10.8.1.2` | spoke del nodo del hub |
| `10.8.1.3` en adelante | spokes de los demás nodos, en el orden en que se unen |

La validación del hub rechaza una red VPN cuya superred se solape con una red de un nodo o con la VPN del clúster. También rechaza una red cuya vecina sea pública: la vecina de `192.168.0.0/16` es `192.169.0.0/16`.

### DNS

El resolutor del hub responde a cada nombre de aplicación con la dirección del spoke del nodo que la sirve. Cuando un spoke abre su DC Samba, el dominio Kerberos (realm) se reenvía al DC, y el hub envía una ruta hacia la dirección del DC a través de ese nodo.

Los nombres proceden de las rutas reales de cada Traefik, leídas con `list-routes`. El conjunto de hosts de Traefik conserva el nombre de una ruta trasladada a otro nodo, por lo que enviaría a los usuarios a un nodo sin esa ruta. Cuando un nombre tiene una ruta en dos nodos, gana el nodo del hub: se trata de una configuración errónea o de una clonación en curso, así que el hub no avisa de ello.

El hub vuelve a resolver los nombres en tres eventos. `hosts-changed` llega de Traefik cuando cambia su conjunto de hosts. `module-removed` cierra un traslado, una clonación o una restauración con sustitución, que dejan el conjunto de hosts sin cambios: las rutas del módulo eliminado se omiten, ya que Traefik puede seguir listándolas durante un momento. `spoke-changed` llega de un nodo del hub cuando se guarda su configuración o cambian sus direcciones: el hub vuelve a leer en el entorno del nodo si comparte su DC Samba, que es el único lugar donde esto se define, y envía o retira la ruta hacia el DC. El core copia el entorno a Redis solo cuando termina una acción. Por eso el nodo escribe `OVPN_EXPOSE_SAMBA` y `OVPN_EXPOSE_SSH` en el Redis del líder antes de publicar, y el hub lee sus propios valores de su entorno. Basta con un solo guardado. También lee las direcciones del nodo, véase [Direcciones de los nodos](#direcciones-de-los-nodos). `module-added` no sirve aquí: el módulo nuevo todavía no tiene ninguna ruta.

### Unión

Ninguna instancia tiene derechos sobre otra. Un nodo solo escribe sus propias claves en Redis: su entorno, y `spoke-changed` en su propio canal de eventos. Un hub publica `hub-changed` en su propio canal. Una concesión como `roadwarrior@any` también se aplica a la propia instancia y sustituye su rol `selfadm`: la restauración y la clonación ya no podrían llamar a `configure-module`. El administrador, o la interfaz del nodo, transporta la solicitud:

1. `request-spoke-certificate` en el nodo crea su clave, una sola vez, y devuelve una solicitud de certificado. La clave nunca sale del nodo.
2. `add-spoke` en el hub la firma con la CA del enlace, que es distinta de la CA de los usuarios, y devuelve la dirección del nodo.
3. `configure-module` en el nodo toma esa respuesta como `join`.

El nodo conserva la respuesta en su copia de seguridad, por lo que una restauración o un nuevo guardado no necesitan una nueva unión. El hub y sus nodos se conocen por el uuid del módulo: una restauración sobre la propia instancia cambia el id del módulo, nunca el uuid. Un spoke sigue a su hub cuando este se traslada: su cliente termina cuando el hub deja de responder, y en el siguiente arranque lee la dirección en la VPN del clúster y el puerto del hub. Un hub clonado con un uuid nuevo necesita que los nodos se vuelvan a unir. Un nodo clonado con un uuid nuevo descarta la unión que copió, para no tomar el enlace de su original: únalo de nuevo desde su configuración. Un nodo restaurado antes que su hub permanece detenido. Un hub publica `hub-changed` en cada guardado, y el nodo arranca entonces.

`remove-spoke` en el hub revoca el certificado de un nodo y termina su enlace a través del socket de gestión del servidor de enlace. El servidor de enlace lee la nueva lista de revocación en la siguiente conexión. El nodo sigue intentándolo hasta que cambia su rol.

### Las acciones sobre los nodos mantienen conectados a los usuarios

El administrador trabaja a menudo a través de la VPN. Por eso `add-spoke`, `remove-spoke` y los eventos nunca reinician el servidor de usuarios: las rutas y los dominios nuevos se aplican en la siguiente sesión de cada cliente. Solo se reinicia el servidor de enlace, cuando cambia la ruta hacia un DC Samba. El servidor de usuarios solo se reinicia cuando `configure-module` cambia su propia configuración. Un guardado del hub conserva el certificado del spoke de su nodo mientras sea válido, por lo que el enlace de ese nodo sigue activo.

### Rendimiento

Un paquete atraviesa tres procesos OpenVPN, el servidor de usuarios, el servidor de enlace y el spoke, y dos traducciones de pasta. En máquinas virtuales de prueba, un cliente alcanzó unos 300 Mbit/s hacia otro nodo, por HTTP, HTTPS y SMB, frente a unos 880 Mbit/s de un servidor OpenVPN en la red del host. Las aplicaciones del nodo del hub siguen el mismo recorrido. El DCO del kernel reduciría este coste, pero un módulo rootless no puede añadir un peer DCO.

## Clonación y traslado

Una clonación o un traslado copian la PKI, las cuentas, los secretos de los autenticadores y el historial. La nueva instancia crea su propio tun y su zona en el nodo de destino, y un hub además su puerto público. Los perfiles conservan el nombre de host antiguo. Vuelven a funcionar cuando ese nombre apunta al nuevo nodo. Con una dirección IP como host que no lleva al nuevo nodo, hay que eliminar las cuentas y crearlas de nuevo, porque el host está bloqueado mientras existan cuentas. Mientras la instancia original siga en ejecución en el mismo nodo, la copia no puede usar el mismo puerto y la misma red, y permanece detenida hasta que se elimina la original.
