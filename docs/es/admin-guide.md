# Guía del administrador

[English](../admin-guide.md) · [Français](../fr/admin-guide.md) · **Español** · [Italiano](../it/admin-guide.md) · [Deutsch](../de/admin-guide.md)

Esta guía es para el administrador de NS8 que gestiona la VPN. Los usuarios de la VPN tienen su
propia [guía del usuario](user-guide.md). Los desarrolladores del módulo tienen
[cómo funciona la red](network.md).

Los ejemplos usan el hub `roadwarrior1` y un segundo nodo con `roadwarrior2`.

## Instalación

El módulo necesita NethServer 8 con core 3.26.0 o posterior, sobre Rocky Linux 9 o Debian 13. Las
versiones anteriores del core no pueden entregar el dispositivo tun a un contenedor rootless en
Debian 13 (NethServer/ns8-core#1422).

```sh
add-module ghcr.io/stephdl/roadwarrior:latest 1
```

La salida del comando devuelve el nombre de la instancia, por ejemplo `roadwarrior1`. El módulo
descarga una segunda imagen, `ghcr.io/stephdl/roadwarrior-server`, que ejecuta OpenVPN y
dnsmasq. Solo puede funcionar una instancia en cada nodo.

## Un hub y sus nodos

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

Cada instancia es un hub, que es el valor predeterminado, o un nodo de un hub. Un hub es una VPN
propia, con su puerto, su red, sus cuentas y su modo de inicio de sesión. Si está solo, sirve
las aplicaciones de su propio nodo. Un nodo de un hub añade su nodo a esa VPN: no tiene usuarios
y no abre ningún puerto público.

Un clúster puede tener una VPN para todos los nodos, o VPN separadas: otros usuarios, otro
dominio de usuarios u otro modo de inicio de sesión.

En máquinas virtuales de prueba, un cliente alcanzó unos 300 Mbit/s hacia otro nodo, por HTTP, HTTPS
y SMB. Espere lo mismo para las aplicaciones del nodo del hub: su tráfico sigue el mismo recorrido.

Para crear una VPN para varios nodos:

1. Instale una instancia en cada nodo que ejecute aplicaciones a las que quiera acceder.
2. Configure una instancia como hub: nombre de host, puerto, red y modo de inicio de sesión.
   Haga esto primero: un nodo solo puede unirse a un hub que ya exista.
3. En cada uno de los demás nodos, abra Configuración, elija **Nodo de un hub** y seleccione el
   hub. El nodo se une a él con un solo guardado.

La página **Nodos** del hub muestra sus nodos, lo que comparte cada uno y el estado de su
enlace. En un nodo de un hub, las páginas Cuentas, Sesiones y Nodos muestran un botón que abre
la misma página en el hub. Desde la línea de comandos:

```sh
api-cli run module/roadwarrior1/list-spokes
api-cli run module/roadwarrior1/remove-spoke --data '{"module_id": "roadwarrior2"}'
```

Para unir un nodo desde la línea de comandos, lleve la solicitud del nodo al hub y después la
respuesta de vuelta:

```sh
csr=$(api-cli run module/roadwarrior2/request-spoke-certificate | jq .csr)
join=$(api-cli run module/roadwarrior1/add-spoke --data "{\"module_id\": \"roadwarrior2\", \"csr\": $csr}")
api-cli run module/roadwarrior2/configure-module --data "{\"mode\": \"spoke\", \"hub\": \"roadwarrior1\", \"expose_samba\": true, \"join\": $join}"
```

`add-spoke` solo firma una solicitud hecha por esa instancia. Una solicitud con el nombre de
otra falla con `csr_mismatch`.

## Configuración

Rellene la página Configuración, o ejecute `configure-module` en el hub:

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

`host`, `port`, `network` y `auth_mode` son obligatorios en un hub. Un nodo de un hub solo envía
`mode`, `hub`, `expose_samba` y `expose_ssh`.

### Campos

Estos campos se aplican a un hub y a un nodo de un hub:

- `mode`: `hub` (predeterminado) o `spoke`, un nodo de un hub.
- `hub`: con `spoke`, la instancia del hub al que se une este nodo, como `roadwarrior1`.
- `expose_samba`: abrir los puertos del controlador de dominio Samba del nodo y enviar una ruta
  hacia él. Véase [Un controlador de dominio en el nodo del
  hub](#un-controlador-de-dominio-en-el-nodo-del-hub).
- `expose_ssh`: aceptar SSH de los usuarios de la VPN, en los puertos donde responde sshd.

Estos campos son solo para un hub:

- `host`: nombre o dirección a la que se conectan los clientes. La primera vez, la página
  Configuración propone el FQDN del nodo. Es preferible un nombre propio, como
  `vpn.example.org`: véase [DNS](#dns).
- `port`: puerto UDP, de 1024 a 65535. Debe estar libre en el nodo. Redirija el puerto en su
  router hacia el nodo.
- `network`: red IPv4 privada de /16 a /28, como `10.8.0.0/24`. El hub ocupa además la red
  contigua para enlazar los nodos, aquí `10.8.1.0/24`. Ese par no debe solaparse con la red del
  clúster ni con una red del nodo, y las dos mitades deben ser privadas. Elija una red más grande
  que el número de cuentas, para que cada cuenta conserve su dirección VPN.
- `auth_mode`: `certificate`, o `certificate_password` para comprobar además la contraseña del
  dominio de usuarios.
- `user_domain`: el dominio de usuarios, obligatorio con `certificate_password`.
- `totp_required`: rechazar las cuentas sin autenticador. Necesita `certificate_password`.
- `full_tunnel`, **Enviar todo el tráfico a través del hub**: enviar todo el tráfico de los
  usuarios a Internet a través del hub. Véase [Todo el tráfico a través del
  hub](#todo-el-tráfico-a-través-del-hub).
- `require_post_quantum`, **Exigir intercambio de claves poscuántico**: aceptar únicamente las
  aplicaciones VPN que lo ofrecen. Desactivado de forma predeterminada. Véase [Exigir el
  intercambio de claves poscuántico](#exigir-el-intercambio-de-claves-poscuántico).
- `lan_access`, **Abrir la red local del hub a la VPN**: abrir las redes de `lan_networks` a los
  usuarios. Véase [Redes situadas detrás del hub](#redes-situadas-detrás-del-hub).
- `lan_networks`, **Redes o direcciones a abrir**: las redes privadas situadas detrás del nodo
  del hub, como `["192.168.1.0/24"]`. Una dirección suelta se guarda como /32. Vacío de forma
  predeterminada.

Cuando una solicitud omite un campo, `full_tunnel`, `require_post_quantum`, `lan_access` y
`lan_networks` conservan su valor guardado. `totp_required`, `expose_samba` y `expose_ssh` pasan
a ser false.

A qué acceden los usuarios de la VPN:

```mermaid
flowchart LR
    U["VPN user"] --> H["hub"]
    H --> N["nodes of the hub<br/>web apps"]
    H -. "with expose_samba" .-> S["Samba domain controllers"]
    H -. "with expose_ssh" .-> SSH["SSH of the nodes"]
    H -. "with lan_access" .-> L["LAN behind the hub node"]
    H -. "with full_tunnel" .-> I["Internet"]
```

Los puertos abiertos en un nodo:

| Puerto | Abierto |
| --- | --- |
| 80/tcp, 443/tcp | siempre, Traefik |
| 53/tcp, 53/udp | siempre, el resolutor |
| Puertos de Samba, NTP 123/udp | con `expose_samba` |
| SSH | con `expose_ssh`, en caso contrario rechazado |

El puerto SSH es aquel en el que responde sshd entre los puertos que abre el cortafuegos del
nodo. El módulo lo comprueba en cada guardado: después de cambiar el puerto de sshd, vuelva a
guardar la configuración.

### Exigir el intercambio de claves poscuántico

De forma predeterminada, los usuarios se conectan con el mejor intercambio de claves que conoce
su aplicación. Una aplicación reciente usa `X25519MLKEM768`, que un futuro ordenador cuántico no
puede romper. Una aplicación más antigua usa `X25519`, y el tráfico que se registre hoy podría
leerse más adelante.

Con **Exigir intercambio de claves poscuántico** activado, en la sección **Seguridad de la
conexión** de la página Configuración, el servidor de usuarios rechaza una aplicación que no
ofrece `X25519MLKEM768` o que está limitada a TLS 1.2. Las aplicaciones compiladas con OpenSSL
anterior a 3.5 están en este caso, como las de Debian 12 o Ubuntu 24.04. La aplicación rechazada
muestra como mucho `TLS handshake failed`, así que avise a los usuarios antes de activarlo.

Antes del cambio, liste las conexiones que se cortarían. Ejecute este comando en el nodo del hub:

```sh
journalctl -t ovpn-server -g "key agreement" | grep -v "key agreement: X25519MLKEM768"
```

Después del cambio, busque los clientes rechazados. Nunca terminan la negociación TLS, por lo que
el primer comando no los muestra:

```sh
journalctl -t ovpn-server -g "no suitable key share|no shared cipher"
```

`no suitable key share` es una aplicación limitada a X25519, `no shared cipher` una aplicación
limitada a TLS 1.2.

Cambiar el interruptor reinicia el hub: todas las sesiones y el enlace de los nodos se cortan una
vez y después vuelven, excepto las aplicaciones más antiguas. Los usuarios conservan su perfil. Al
desactivarlo, todas las aplicaciones pueden volver a conectarse. El enlace de los nodos exige
siempre el intercambio poscuántico, con este interruptor o sin él.

### Un controlador de dominio en el nodo del hub

Un controlador de dominio puede ejecutarse en el mismo nodo que el hub, incluso en la dirección
principal del nodo. Con `expose_samba` activado, los usuarios acceden a él a través de la VPN, y
él ve su dirección VPN. Vuelva a guardar la configuración del hub después de añadir un controlador
de dominio o de cambiar su dirección.

Lo que abre su dirección depende de dónde esté:

- En la tarjeta principal del nodo, la dirección principal o una segunda: solo los puertos de
  Samba y el ping. SSH, cluster-admin en 80 y 443, 9090 y 9100 permanecen cerrados, incluso con
  `expose_ssh` activado.
- En otra tarjeta, o en otro nodo: los puertos de la tabla anterior. 80 y 443 están abiertos,
  incluido cluster-admin, y SSH con `expose_ssh` activado. 9090 y 9100 permanecen cerrados.

La VPN toma el tráfico hacia la dirección de un controlador de dominio compartido, a menudo la
dirección LAN de su nodo. SSH hacia esa dirección falla entonces, salvo en el segundo caso con
`expose_ssh` activado. SSH hacia la dirección pública del nodo sigue funcionando.

Un usuario en la oficina, en una red privada, no recibe ninguna ruta hacia el controlador de
dominio cuando esa es también la dirección del servidor. El equipo accede a él directamente por la
LAN, y el dominio Kerberos (realm) se sigue resolviendo a través de la VPN.

Si el router de la oficina oculta el origen de las conexiones que redirige desde Internet al hub,
todos los usuarios parecen usuarios de la oficina. En ese caso, los usuarios de fuera no acceden a
este controlador de dominio.

### Todo el tráfico a través del hub

Con `full_tunnel` activado, los usuarios acceden a Internet a través del hub, con la dirección
pública del nodo del hub. Tenga en cuenta:

- No se filtra ningún puerto hacia Internet. El spam o un ataque desde un portátil infectado
  salen con la dirección de su nodo.
- La LAN situada detrás del nodo del hub permanece cerrada, salvo que
  [la abra](#redes-situadas-detrás-del-hub).
- Los clientes rechazan IPv6: un sitio solo IPv6 no se abre, un sitio con ambos se abre por
  IPv4.
- Las consultas DNS van al resolutor del hub. Los clientes Windows reciben además
  `block-outside-dns`. El comando `openvpn` en Linux necesita una opción más, indicada en la
  [guía del usuario](user-guide.md#linux-con-el-comando-openvpn).

Un cambio de este ajuste cierra una vez todas las sesiones VPN, así que hágalo cuando no haya
nadie conectado. Indique a los usuarios que hagan esto cada vez que lo active o lo desactive:

- Todos: descargar un perfil nuevo. Con el ajuste activado, el cliente vuelve entonces solo tras
  una interrupción prolongada. Con el ajuste desactivado, el cliente sigue al hub si cambia su
  dirección.
- Con NetworkManager: cambiar `never-default` y después desactivar y volver a activar la VPN.
  Hasta entonces la VPN aparece como conectada, pero el tráfico sale fuera de ella, o se pierde
  Internet. La [guía del usuario](user-guide.md#linux-con-networkmanager) indica los comandos.
- Con el comando `openvpn`: cuando el ajuste está activado, añadir la opción DNS de la guía del
  usuario. El comando se reconecta solo. En un sistema Linux con IPv6 desactivado, se detiene con
  `Linux can't add IPv6 to interface tun0` hasta que el usuario añade la opción de la
  [guía del usuario](user-guide.md#linux-con-el-comando-openvpn).

`get-configuration` devuelve `exit_state`, leído de las reglas cargadas:

| `exit_state` | Significado |
| --- | --- |
| `off` | `full_tunnel` está desactivado, o la instancia es un nodo de un hub |
| `open` | los usuarios acceden a Internet a través del hub |
| `closed` | el hub no pudo cargar sus reglas. Los usuarios acceden a los nodos, no a Internet |
| `unknown` | el servidor está detenido, o sus reglas todavía no están cargadas |

Cuando es `closed`, la página Configuración muestra un error. Lea los registros del módulo y
después vuelva a guardar la configuración o desactive la opción.

### Redes situadas detrás del hub

Active `lan_access` e indique en `lan_networks` las redes a las que pueden acceder los usuarios,
como la de una impresora o un NAS. Funciona con `full_tunnel` activado o desactivado, y en una
segunda tarjeta de red del nodo. La salida a Internet no lo necesita.

Antes de rellenar la lista, actualice la instancia de todos los nodos de este hub. Cada nodo
publica las direcciones de su máquina para que el hub pueda rechazarlas. Mientras un nodo no las
haya publicado, la LAN permanece cerrada para todos. La salida a Internet y los nodos permanecen
abiertos.

Elija las redes:

- Liste las redes más pequeñas que necesite, hasta una sola dirección. También se accede al
  router de una red listada, con su página de administración.
- Un usuario cuya red doméstica usa las mismas direcciones que una red listada solo accede a una
  de las dos. Elija una red de oficina que se use poco en los hogares, no `192.168.0.0/24` ni
  `192.168.1.0/24`.
- Debajo de la lista, la página Configuración muestra un botón para cada red privada de las
  tarjetas del nodo del hub que todavía no está en la lista. Un clic la añade, y no se guarda nada
  hasta que usted guarda. Un nodo en un contenedor no tiene tarjeta propia, por lo que no recibe
  ningún botón: escriba la red.
- En un servidor alquilado, la red de un botón puede pertenecer al proveedor y a otros clientes.
  Añádala solo si en ella están sus propios dispositivos.

A qué acceden los usuarios:

- Los dispositivos ven la dirección del nodo del hub, no la dirección VPN del usuario. No pueden
  distinguir a los usuarios.
- El nodo del hub y todos los nodos de este hub permanecen cerrados a través de la LAN, en todos
  los puertos. Los usuarios acceden a ellos a través de la VPN. Una dirección añadida más tarde a
  un nodo solo se rechaza después de que se reinicie la unidad VPN de ese nodo, o después de
  guardar el nodo o el hub.
- A un nodo del clúster que no es un nodo de este hub se accede como a cualquier equipo de la
  LAN, SSH incluido. Conviértalo en un nodo de este hub, o deje su red fuera de la lista.
- Un usuario en la oficina, en una red listada, no recibe ninguna ruta hacia ella: el equipo
  accede a ella directamente. Lo mismo ocurre con un usuario en otra red privada de la oficina
  cuando la dirección del servidor está en una red listada. Los registros del módulo indican la
  cuenta y la ruta omitida. Si el router de la oficina oculta el origen de las conexiones que
  redirige desde Internet al hub, todos los usuarios parecen usuarios de la oficina y no reciben
  ninguna ruta hacia esa red.
- Un nombre de la LAN solo funciona cuando el nodo del hub lo resuelve. Con `full_tunnel`
  desactivado, los usuarios solo envían al hub los dominios de las aplicaciones: un nombre de la
  LAN bajo el dominio padre del nodo funciona, un nombre como `printer.lan` no. Use la dirección
  IP. Con `full_tunnel` activado, funciona cualquier nombre que el nodo resuelva.

Cuando cambia la lista, los usuarios siguen conectados:

- Una red eliminada se cierra de inmediato, incluidas las conexiones abiertas, incluso para un
  dispositivo que sigue enviando, como una cámara.
- Una red nueva llega en la siguiente conexión de cada usuario.
- Indique a los usuarios de NetworkManager que desactiven y vuelvan a activar la VPN. De lo
  contrario, pierden sus rutas VPN en la siguiente reconexión automática y su tráfico sale fuera
  de la VPN. El comando `openvpn` no necesita nada.

Cuando desactiva el acceso, el hub no tiene ninguna ruta ni ninguna regla para la LAN, y conserva
la lista para la próxima vez. Desde la línea de comandos:

- `lan_access: true` necesita una lista, enviada o guardada; si no, falla con
  `lan_networks_required`.
- Una lista enviada sin `lan_access` solo se guarda cuando el acceso se desactivó con
  `lan_access: false`. En los demás casos abre la LAN de inmediato, incluso en un hub que nunca tuvo una lista.
  Envíe `lan_access: false` con la lista para mantenerla cerrada.
- `lan_networks: []` sin `lan_access` cierra la LAN, pero no desactiva el acceso: la próxima lista
  vuelve a abrirla.

La actualización que añadió `lan_access` lo activa en un hub que ya tenía una lista. Antes de
volver a una versión sin él, vacíe la lista: esa versión abre una lista conservada.

#### Estado de la LAN

`get-configuration` devuelve:

- `lan_access`: true cuando el acceso está activado y la lista no está vacía.
- `lan_networks`: la lista guardada, también cuando el acceso está desactivado. No indica que la
  LAN esté abierta.
- `node_networks`: las redes de los botones.
- `lan_state`: leído de las reglas cargadas, véase más abajo.
- `lan_blocked_by`: los nodos que no publicaron sus direcciones. Vacío cuando el acceso está
  desactivado o la lista está vacía.

| `lan_state` | Significado | Qué hacer |
| --- | --- | --- |
| `off` | el acceso está desactivado o la lista está vacía, y ninguna regla acepta una red, o la instancia es un nodo de un hub | nada |
| `open` | las reglas aceptan las redes listadas | nada. Con el acceso desactivado o una lista vacía, un guardado fallido dejó cargadas las reglas antiguas: guarde de nuevo |
| `closed` | el hub no pudo cargar sus reglas, o `lan_blocked_by` nombra un nodo. Los usuarios acceden a los nodos, no a la LAN | lea los registros del módulo. Actualice la instancia de cada nodo que se nombra, o quítelo del hub si se ha ido. Después vuelva a guardar la configuración del hub |
| `unknown` | el servidor está detenido, o sus reglas todavía no están cargadas | inicie el servidor, o espere |

Un guardado falla cuando el hub no puede recargar sus reglas. En ese caso, las reglas antiguas
pueden seguir cargadas, por lo que una red eliminada puede seguir abierta. El registro indica lo que
está cargado cuando el hub puede leerlo, y también `lan_state` y `exit_state`: `exit_state` es
`open` con `full_tunnel` desactivado cuando las reglas antiguas siguen cargadas. Lea los registros
del módulo y después guarde de nuevo.

Un nodo envía sus direcciones al nodo líder. Mientras el líder está apagado, el hub conserva las
direcciones antiguas de un nodo, por lo que una nueva responde a través de la LAN. Si un nodo
cambió de dirección durante una interrupción del líder, guarde la configuración del hub después de
ella.

### Ajustes bloqueados

Mientras existan cuentas, `host`, `port`, `network` y `auth_mode` no se pueden cambiar. El
nombre de host, el puerto y la petición de inicio de sesión están escritos en todos los perfiles
ya enviados, y la red en las listas de direcciones permitidas de las rutas HTTP. Elimine todas
las cuentas para cambiarlos.

### Errores de validación

| Error | Significado |
| --- | --- |
| `invalid_network` | no es una dirección de red |
| `network_not_allowed` | no es IPv4 privada, o está fuera de /16 a /28 |
| `network_overlap` | la red o su mitad de enlace se solapa con la red del clúster o con una red del nodo |
| `link_not_private` | la mitad de enlace es pública, como con `192.168.0.0/16` |
| `port_in_use` | otro servicio usa el puerto UDP |
| `host_locked`, `port_locked`, `network_locked`, `auth_mode_locked` | existen cuentas |
| `user_domain_required`, `user_domain_not_found` | modo con contraseña sin un dominio válido |
| `totp_needs_password` | `totp_required` en el modo de certificado |
| `hub_not_found` | el hub no existe |
| `not_joined` | envíe la respuesta de `add-spoke` como `join` |
| `link_overlap` | la red de enlace del hub se solapa con una red de este nodo |
| `accounts_exist` | un nodo de un hub no tiene usuarios: elimínelos primero |
| `hub_has_spokes` | quite los demás nodos antes de abandonar el rol de hub o de cambiar la red |
| `lan_networks_required` | `lan_access` es true con una lista vacía, o sin ninguna enviada ni guardada |
| `invalid_lan_network` | una entrada de `lan_networks` no es una red o dirección IPv4, o tiene bits de host, como `192.168.1.5/24` |
| `lan_network_not_private` | una entrada de `lan_networks` está fuera de `10.0.0.0/8`, `172.16.0.0/12` y `192.168.0.0/16` |
| `lan_network_overlap` | una entrada de `lan_networks` se solapa con la red VPN, su mitad de enlace o la red del clúster |
| `too_many_lan_networks` | más de 20 entradas en `lan_networks` |

Los errores de `lan_networks` dan como valor la entrada incorrecta. El solapamiento solo se
comprueba cuando el acceso queda activado: una lista conservada puede solaparse con una nueva
red VPN o de clúster mientras el acceso está desactivado, y al activarlo se comprueba de nuevo.
Una restauración también comprueba la lista guardada frente al clúster cuando el acceso está
activado: si hay solapamiento, el hub permanece detenido hasta que corrija la lista.

Guardar mantiene conectados a los usuarios cuando solo cambian el resolutor o las rutas, por
ejemplo `expose_samba`. Un cambio de la configuración del servidor lo reinicia y corta las
sesiones.

## Reservar una aplicación para los usuarios de la VPN

Para cerrar una aplicación web a Internet y reservarla para los usuarios de la VPN, pegue la red
VPN, por ejemplo `10.8.0.0/24`, en **Restrict access from** (restringir el acceso desde) de la ruta
HTTP de la aplicación. Traefik responde entonces 403 a todos los demás. Esto funciona en todos
los nodos del hub: el nodo ve la dirección VPN del usuario.

## Cuentas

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

Los nombres cumplen `^[A-Za-z0-9][A-Za-z0-9._-]{0,63}$`, y `server` está reservado. En el modo
con contraseña, use el nombre de usuario del dominio de usuarios: el inicio de sesión debe
coincidir con el nombre del certificado.

`list-accounts` devuelve, para cada cuenta, el estado del certificado, el estado del
autenticador, el estado de la sesión, el indicador de cuenta deshabilitada, la creación y la
hora del último inicio de sesión. También devuelve `expires_at`, vacío si no hay fecha de fin, y
`expired`, con valor true una vez que el nodo del hub la ha superado, y los permisos guardados
`allow_internet` y `allow_lan`.

- `remove-account` revoca el certificado y cierra la sesión.
- `disable-account` cierra la sesión y rechaza todas las nuevas, en todos los modos de inicio de
  sesión. El certificado sigue siendo válido, por lo que `enable-account` devuelve el acceso con
  el mismo perfil. Una cuenta deshabilitada no puede obtener, confirmar ni restablecer un
  autenticador, ni renovar su certificado.
- `renew-account` revoca el certificado, emite uno nuevo y cierra la sesión. El autenticador y
  el historial de inicios de sesión se conservan. El perfil antiguo deja de funcionar, así que
  envíe el nuevo. Úselo cuando se pierda un portátil pero la cuenta deba mantenerse.
- `kill-session` cierra la sesión abierta e indica al cliente que se detenga en lugar de
  reconectarse. El token de sesión también deja de funcionar, por lo que el usuario escribe de
  nuevo la contraseña y el código. Devuelve `no_session` si la cuenta no está conectada.

Estas cuatro acciones fallan cuando la sesión abierta no se puede cerrar: puede seguir abierta.
`disable-account` y `renew-account` han guardado su cambio: ejecute `kill-session` para
reintentarlo. `remove-account` ha revocado el certificado pero conserva la cuenta: ejecútelo de
nuevo.

Los certificados y la lista de revocación duran 10 años, la CA 20 años. La página Estado avisa
90 días antes de que caduque la CA.

### Fecha de fin

Desde su fecha de fin, una cuenta se rechaza en todos los modos de inicio de sesión, como una
cuenta deshabilitada. Sin fecha no hay límite.

```sh
api-cli run module/roadwarrior1/add-account --data '{"name": "john", "expires_at": "2027-01-01T00:00:00Z"}'
api-cli run module/roadwarrior1/set-account-expiry --data '{"name": "john", "expires_at": "2027-07-01T00:00:00Z"}'
api-cli run module/roadwarrior1/set-account-expiry --data '{"name": "john", "expires_at": ""}'
```

- `expires_at` es el primer segundo de rechazo, en UTC, según el reloj del nodo del hub.
- La página Cuentas pide el último día de acceso, en la zona horaria del navegador. Envía la
  medianoche con la que termina ese día.
- `set-account-expiry` necesita los dos campos. Un `expires_at` vacío elimina la fecha. Si falta,
  es un error y no cambia nada.
- Otro formato de fecha se rechaza con `invalid_expires_at`, una fecha actual o pasada con
  `expires_at_past`. Enviar la fecha ya guardada no hace nada, aunque sea pasada, salvo después de
  una sesión que no se pudo cerrar, véase más abajo.
- Una cuenta caducada conserva su certificado y su perfil: una fecha posterior, o ninguna fecha,
  permite que el mismo perfil vuelva a conectarse. Mientras está caducada, todavía puede
  habilitarla, renovarla, configurar su autenticador o descargar su perfil.
- `enable-account` no cambia la fecha. Una cuenta deshabilitada y caducada se rechaza como
  deshabilitada.

Qué ocurre con una sesión abierta:

- En la fecha de fin, el servidor cierra la sesión. El cliente parece conectado durante alrededor
  de un minuto más, pero no pasa ningún tráfico. Después lo intenta de nuevo y es rechazado.
- Una fecha más cercana, o una primera fecha, cierra de inmediato la sesión. El usuario vuelve a
  conectarse a mano, con la contraseña en el modo con contraseña, y recibe el nuevo límite.
- Una fecha posterior, o ninguna fecha, mantiene la sesión. Aun así, se cierra en la fecha antigua
  y después el cliente vuelve solo en alrededor de un minuto.
- Si la sesión no se puede cerrar, `set-account-expiry` falla y su registro lo indica. La fecha se
  guarda, pero la sesión puede seguir abierta. Envíe la misma fecha de nuevo para reintentarlo.

Una fecha de fin cambiada a mano en `accounts.json` que el módulo no puede leer rechaza la cuenta,
con `account_expired` en el historial de inicios de sesión. `list-accounts` la muestra como
caducada. Defina una fecha nueva con `set-account-expiry`.

### Internet y red local por cuenta

`allow_internet` permite a una cuenta salir a Internet a través del hub. `allow_lan` le permite
acceder a las redes situadas detrás del hub. Ambos están activados de forma predeterminada.

```sh
api-cli run module/roadwarrior1/add-account --data '{"name": "john", "allow_internet": false}'
api-cli run module/roadwarrior1/set-account-rights --data '{"name": "john", "allow_internet": true, "allow_lan": false}'
```

- `add-account` admite ambos campos como opción. Un campo ausente concede el permiso.
- `set-account-rights` necesita los tres campos. Un campo ausente es un error y no cambia nada.
  Una cuenta desconocida falla con `account_not_found`.
- Los ajustes del hub siguen siendo los interruptores principales. Un permiso no da nada mientras
  `full_tunnel` o `lan_access` estén desactivados, pero se conserva para cuando se vuelva a activar
  el ajuste. `list-accounts` devuelve los permisos guardados en ambos casos.

Qué hace un cambio en una sesión abierta:

- Un permiso retirado cierra de inmediato el acceso y la sesión de esa cuenta, incluso cuando el
  ajuste del hub está desactivado. Los demás usuarios siguen conectados. El usuario vuelve a
  conectarse a mano, con la contraseña en el modo con contraseña.
- Un permiso concedido mantiene la sesión. Funciona en la siguiente conexión: el usuario desactiva
  y vuelve a activar la VPN.
- Si la sesión no se puede cerrar, `set-account-rights` falla y su registro lo indica. Los permisos
  se guardan. Envíe los mismos valores de nuevo: cierra la sesión si la cuenta sigue sin tener el
  permiso. Sin un fallo así, los mismos valores no cierran la sesión de nadie, y solo vuelven a
  escribir los permisos para el servidor.
- Funciona también con el servidor detenido o todavía arrancando.

Lo que los permisos no cubren:

- Todas las cuentas siguen accediendo a las aplicaciones web de los nodos, a un DC Samba
  compartido en sus puertos y al SSH de un nodo que lo abra.
- El resolutor del hub sigue respondiendo a todos los nombres, también a una cuenta sin el
  permiso de Internet. Un túnel DNS sigue siendo posible.
- Una cuenta sin el permiso de Internet conserva su propia conexión a Internet. Un
  `redirect-gateway` añadido a su perfil no consigue sacar nada a través del hub.
- Con NetworkManager, ese usuario no tiene Internet en absoluto hasta que la conexión VPN se
  limite a sus propias redes, como en un hub con `full_tunnel` desactivado. No hay fugas. La
  [guía del usuario](user-guide.md#linux-con-networkmanager) indica la opción.

Cuando algo va mal en un inicio de sesión o en el archivo, la cuenta obtiene menos acceso:

- Si el hub no puede leer o aplicar los permisos en un inicio de sesión, la cuenta solo accede a los
  nodos, y el registro del servidor indica el motivo.
- Si el hub no puede saber si la dirección VPN conserva todavía un permiso de su último usuario,
  rechaza el inicio de sesión con `error` en el historial de inicios de sesión.
- Un valor distinto de `true` o `false`, escrito a mano en `accounts.json`, no concede ningún
  permiso, y el módulo lo anota en el registro. `set-account-rights` vuelve a escribir un valor
  limpio.

Volver a una versión sin los permisos devuelve ambos a todas las cuentas.

### Perfil

En la página Cuentas, **Descargar perfil** entrega `NAME@HOST.ovpn`. **Descargar archivo ZIP**
entrega un zip con el mismo perfil, las claves en archivos separados (`ca.crt`, `NAME.crt`,
`NAME.key`, `tls-crypt.key`) y un segundo perfil, `NAME@HOST-separate-files.ovpn`, que apunta a
ellos. Use el archivo comprimido para un cliente que pida cada archivo por separado, como la
configuración de red de GNOME.

El perfil contiene la CA, el certificado y la clave del cliente, y la clave tls-crypt. El servidor
envía las rutas y los ajustes DNS en cada conexión, y pide el código del autenticador cuando la
cuenta tiene uno. Así, el perfil sigue funcionando cuando se configura un autenticador más
adelante.

En el modo de certificado, el perfil por sí solo da acceso. Envíelo por un canal seguro, con
la [guía del usuario](user-guide.md).

Desde la línea de comandos:

```sh
api-cli run module/roadwarrior1/download-client-config --data '{"name": "john"}'
```

`download-client-config`, `enroll-totp` y `get-login-history` cifran su salida cuando reciben una
`public_key`, como la que envía la interfaz. Sin ella, la salida está en texto plano. El core la
conserva en Redis durante algunas horas y la replica a todos los nodos, con la clave del cliente,
el secreto TOTP o el historial. Use esa forma solo para resolver problemas, como root.

## Autenticador (TOTP)

En el modo con contraseña, una cuenta también puede pedir un código de 6 dígitos de una
aplicación de autenticación.

1. En la página Cuentas, elija **Configurar autenticador** para la cuenta, con el usuario a su
   lado o en una llamada.
2. El usuario escanea el código QR con una aplicación como FreeOTP, Aegis o Google
   Authenticator, o escribe el secreto.
3. Escriba el código que muestra la aplicación. El autenticador queda activo una vez aceptado el
   código.

El secreto se muestra una sola vez. Una nueva configuración lo sustituye, y el secreto anterior
sigue activo hasta que se confirma el nuevo. **Quitar autenticador** lo elimina: el usuario
inicia sesión entonces solo con la contraseña, o no puede iniciar sesión en absoluto cuando
`totp_required` está activado.

```sh
api-cli run module/roadwarrior1/enroll-totp --data '{"name": "john"}'
api-cli run module/roadwarrior1/confirm-totp --data '{"name": "john", "code": "123456"}'
api-cli run module/roadwarrior1/reset-totp --data '{"name": "john"}'
```

Los códigos usan SHA-1, 6 dígitos e intervalos de 30 segundos, con un intervalo de tolerancia a
cada lado. Un código sirve una sola vez. Solo se consume cuando la contraseña es correcta.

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

El desafío dura 3 minutos y sirve una sola vez: un código incorrecto devuelve al usuario a la
contraseña. El token de sesión cubre las renegociaciones y las reconexiones cortas durante 12
horas, así que no se le vuelve a preguntar al usuario.

## Historial de inicios de sesión

La página Cuentas muestra el historial de cada cuenta con un filtro de fechas, y lo descarga en
formato JSON, por cuenta o para todas las cuentas.

```sh
api-cli run module/roadwarrior1/get-login-history --data '{}'
api-cli run module/roadwarrior1/get-login-history --data '{"name": "john"}'
api-cli run module/roadwarrior1/get-login-history --data '{"name": "john", "from": 1767225600, "to": 1769904000}'
```

Devuelve los inicios de sesión, los cierres de sesión y los intentos rechazados, los más
recientes primero. Un cierre de sesión incluye la duración de la sesión y el tráfico. Un rechazo
incluye un motivo: `wrong_password`, `wrong_code`, `challenge_expired`, `code_reused`,
`account_disabled`, `account_expired`, `totp_not_enrolled`, `certificate_mismatch` o `error`.

Tres campos opcionales:

- `from` y `to`: el período, en segundos desde 1970. Un evento en `from` se devuelve, un evento en
  `to` no.
- `public_key`: clave RSA-OAEP SPKI en base64. La salida es entonces solo `sealed`, con `encoding`
  con el valor `gzip`: el historial se comprime con gzip y después se cifra. [Perfil](#perfil)
  explica por qué usarlo.

| Error | Significado |
| --- | --- |
| `invalid_period` | `from` no es inferior a `to` |
| `invalid_public_key` | no es una clave RSA de 2048 bits o más |
| `server_not_running` | se envió una clave mientras el servidor está detenido. Sin clave, la lista está vacía |
| `history_too_large` | el resultado sellado supera 7.5 MB de gzip: elija un período más corto |

No se recorta nada en silencio: un fallo al leer el historial también hace fallar la acción.

El servidor conserva un año de eventos. En una instancia con mucha actividad, cuando el archivo
supera 32 MB, solo quedan los últimos 100000 eventos.

El botón **Descargar el historial de inicios de sesión** de la página Cuentas abre una ventana
para elegir el período, los últimos 30 días de forma predeterminada, hoy incluido. Ambos días se
incluyen completos, en la zona horaria del navegador. Borre una fecha para dejar ese extremo
abierto. Si el resultado es demasiado grande, elija un período más corto. La descarga se cifra
para el navegador, y el archivo JSON está en texto plano.

### Bloquear las direcciones que intentan adivinar contraseñas

CrowdSec puede leer los inicios de sesión rechazados del hub. En el nodo del hub, instale el
módulo CrowdSec y habilite la colección `pserranoa/openvpn`. Bloquea una dirección IPv4 después
de unos pocos rechazos en poco tiempo.

Solo cuentan una contraseña incorrecta, un código incorrecto y un certificado de otro usuario.
Una cuenta deshabilitada o caducada no cuenta. Para ver estas líneas:

```sh
journalctl -t ovpn-server -g "TLS Auth Error: ovpn-auth"
```

La colección cuenta además los paquetes enviados sin la clave del servidor,
`tls-crypt unwrapping failed`. Su dirección de origen se puede falsificar, así que añada sus direcciones
fijas a la lista de permitidos de CrowdSec. Los usuarios que están detrás de una misma dirección
pública comparten el mismo bloqueo.

## Sesiones

La página **Sesiones** muestra las sesiones abiertas, se actualiza cada 30 segundos y puede
desconectar una. `get-vpn-status` devuelve si el servidor está en ejecución, las sesiones
abiertas y la fecha de caducidad de la CA.

## DNS

El hub ejecuta un resolutor en la primera dirección de la red VPN, por ejemplo `10.8.0.1`.
Responde a los nombres de host de las rutas HTTP de todos los nodos del hub con la dirección de
ese nodo en la VPN. Reenvía el dominio Kerberos (realm) de Samba de cada controlador de dominio
compartido a ese controlador. Los demás nombres van al resolutor del nodo del hub.

Por tanto, con la VPN conectada, todos los sitios alojados en estos nodos se abren a través del
túnel, incluidos los sitios públicos, incluso con `full_tunnel` desactivado. Solo queda excluido el
host del servidor VPN. Traefik ve la dirección VPN del cliente, no su dirección pública. Cuando la
VPN está caída, los mismos nombres vuelven a dar su dirección habitual. Vea [cómo
funciona](network.md#dns).

Un nodo del clúster que no se ha unido al hub no está en esta lista. Sus sitios conservan su
dirección habitual, a menudo la pública, y una aplicación reservada para la red VPN responde allí
403. Para acceder a ellos a través de la VPN, instale una instancia en ese nodo y elija **Nodo de un
hub**.

Use un nombre dedicado para el servidor VPN, como `vpn.example.org`. Con `full_tunnel`
desactivado, este nombre nunca se resuelve a través de la VPN, de modo que un cliente siempre puede
reconectarse. Si es el FQDN del nodo, cluster-admin en ese nombre queda fuera del túnel. Con
`full_tunnel` activado, el cliente consulta todos los nombres a través de la VPN, y un perfil
creado con ese ajuste resuelve el nombre del servidor antes de conectarse.

El DNS dividido necesita un cliente OpenVPN 2.6 o posterior. El servidor ejecuta OpenVPN 2.7.
Los clientes más antiguos se conectan igualmente, pero puede que no usen el resolutor de la VPN.

## Reservar cluster-admin para la VPN

cluster-admin se ejecuta en el nodo líder. A través de la VPN responde en la dirección de enlace
de ese nodo, por ejemplo `https://10.8.1.2/cluster-admin/` con la red `10.8.0.0/24`. La página
Configuración del hub muestra esta URL mientras el enlace del líder está activo. En cambio,
muestra una advertencia cuando el líder no es un nodo del hub o su enlace está caído. La página
Nodos y `list-spokes` dan la dirección de todos los nodos: el líder es el que tiene
`"leader": true`.

Para reservar cluster-admin a los usuarios de la VPN, pegue la red VPN en **Restrict access from**
(restringir el acceso desde) de la ruta HTTP `cluster-admin`. El navegador muestra una advertencia
sobre el certificado en esa URL: no está emitido para una dirección IP.

Cuando la VPN está caída, cluster-admin responde entonces 403 a todos. Conserve el acceso SSH al
líder. Para volver a abrirlo, lea la ruta, vacíe su lista de direcciones permitidas y escríbala
de nuevo:

```sh
api-cli run module/traefik1/get-route --data '{"instance": "cluster-admin"}' |
  jq '.ip_allowlist = []' |
  api-cli run module/traefik1/set-route --data -
```

Sustituya `traefik1`, las dos veces, por la instancia de Traefik del líder.

## Equipos Windows en el dominio

Con `expose_samba` activado, la VPN abre los puertos del controlador de dominio, incluido NTP, y
el dominio Kerberos (realm) se resuelve a través del túnel.

Un equipo ya unido al dominio abre la sesión con sus credenciales en caché y después el usuario
conecta la VPN. A partir de ahí funcionan Kerberos, los recursos compartidos y las directivas de
grupo, las directivas en su siguiente actualización.

Un inicio de sesión de red antes de la sesión, para un usuario nuevo o una contraseña caducada,
necesita que la VPN esté activa antes de que Windows pida la contraseña. Solo el modo `certificate`
lo permite, con el perfil iniciado por el servicio de OpenVPN: la VPN no comprueba ninguna
contraseña ni código TOTP.

## Copia de seguridad, restauración, clonación y traslado

La copia de seguridad contiene:

- la configuración, con el acceso a las redes situadas detrás del hub y su lista, activado o
  desactivado
- la PKI con la lista de revocación
- las cuentas con su fecha de fin, sus permisos, el secreto del autenticador, los códigos usados y
  la dirección VPN
- el historial de inicios de sesión
- en un nodo de un hub, su clave de enlace y su certificado

Una restauración, una clonación o un traslado vuelven a ejecutar `configure-module` con la
configuración guardada. Crea el tun, la zona del cortafuegos y, en un hub, el puerto público en el
nodo de destino. La CA es la misma, por lo que los perfiles ya enviados siguen siendo válidos.
Vuelven a funcionar cuando el nombre de host apunte al nuevo nodo. Si el nombre de host es una
dirección IP que no lleva al nuevo nodo, elimine las cuentas, cambie el nombre de host y después
cree las cuentas de nuevo: el nombre de host está [bloqueado](#ajustes-bloqueados) mientras existan
cuentas.

En el mismo nodo que la instancia original, la copia no puede usar el mismo puerto y la misma
red. Permanece detenida y anota el conflicto en el registro. Cuando se elimina la original, la
copia arranca sola: así termina una restauración o un traslado con "replace". Tras una clonación
simple, elimine la original o cambie la configuración de la copia.

El clon de un nodo de un hub no reutiliza la unión de su original: vuelva a unir el clon al hub.
Tras clonar un hub, los nodos siguen con el original: únalos al clon si los quiere allí. Un nodo
restaurado antes que su hub permanece detenido y arranca cuando se configura el hub.

## Desinstalación

```sh
remove-module --no-preserve roadwarrior1
```

Los perfiles de los usuarios de un hub dejan de funcionar.

## Resolución de problemas

Un usuario no puede conectarse:

- Compruebe que el puerto UDP está redirigido al nodo y que `host` se resuelve a la dirección
  pública.
- Lea el motivo del rechazo en el historial de inicios de sesión de la cuenta.
- Lea los registros del módulo en la interfaz de NS8.
- `TLS handshake failed` en la aplicación: la red puede bloquear la VPN, o la aplicación es
  demasiado antigua para **Exigir intercambio de claves poscuántico**. [Esa
  sección](#exigir-el-intercambio-de-claves-poscuántico) indica el comando que muestra las
  aplicaciones rechazadas. Si el comando muestra la aplicación, el usuario la actualiza, o usted
  desactiva el interruptor. Si no, examine primero la red y el servidor.
- `Linux can't add IPv6 to interface tun0` con el comando `openvpn`: IPv6 está desactivado en ese
  sistema y `full_tunnel` está activado. El usuario añade la opción de la
  [guía del usuario](user-guide.md#linux-con-el-comando-openvpn).

Un usuario se conecta pero no puede abrir una aplicación:

- Siga las comprobaciones de la [guía del usuario](user-guide.md#comprobar-la-conexión).
- En Linux con NetworkManager, compruebe que la conexión usa la VPN solo para sus propias redes
  cuando `full_tunnel` está desactivado, y para todo el tráfico cuando está activado.
- Compruebe que la ruta de la aplicación permite la red VPN, o permite a todos.

Un usuario de NetworkManager sigue conectado pero algo no funciona. En ambos casos, el usuario
desactiva y vuelve a activar la VPN:

- La web funciona pero las aplicaciones de la empresa no: la VPN perdió sus rutas después de un
  cambio de `full_tunnel` o de las redes situadas detrás del hub, y el tráfico sale fuera de la
  VPN. Un reinicio del hub rara vez provoca lo mismo, véase [Direcciones VPN
  estables](network.md#direcciones-vpn-estables).
- No funciona nada después de una interrupción prolongada del hub, ni siquiera la web: la VPN está
  bloqueada. Esto ocurre con un nombre de host en el perfil.

Un nodo muestra su enlace caído en la página Nodos: compruebe que el hub está en ejecución y que
la VPN del clúster entre ambos nodos funciona.

cluster-admin responde 403: su ruta solo permite la red VPN, y usted está fuera de la VPN o la
VPN está caída. Conecte la VPN, o vuelva a abrir la ruta por SSH en el líder con el comando de
[Reservar cluster-admin para la VPN](#reservar-cluster-admin-para-la-vpn).
