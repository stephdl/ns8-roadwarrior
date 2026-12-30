# Guía del administrador

[English](../admin-guide.md) · [Français](../fr/admin-guide.md) · **Español** · [Italiano](../it/admin-guide.md) · [Deutsch](../de/admin-guide.md)

Esta guía es para el administrador de NS8 que gestiona la VPN. Los usuarios de la VPN tienen su
propia [guía del usuario](user-guide.md). El recorrido de los paquetes, el inicio de sesión y el
DNS se explican en [cómo funciona la red](network.md).

Los ejemplos usan el hub `roadwarrior1` y un segundo nodo con `roadwarrior2`.

## Instalación

El módulo necesita NethServer 8 con core 3.26.0 o posterior. Las versiones anteriores del core
no pueden entregar el dispositivo tun a un contenedor rootless en Debian 13
(NethServer/ns8-core#1422). Funciona en Rocky Linux 9 y Debian 13.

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

Para crear una VPN para varios nodos:

1. Instale una instancia en cada nodo que ejecute aplicaciones a las que quiera acceder.
2. Configure una instancia como hub: nombre de host, puerto, red y modo de inicio de sesión.
   Haga esto primero: un nodo solo puede unirse a un hub que ya exista.
3. En cada uno de los demás nodos, abra Configuración, elija **Nodo de un hub** y seleccione el
   hub. El nodo se une a él con un solo guardado.

La página **Nodos** del hub muestra sus nodos, lo que comparte cada uno y el estado de su
enlace. En un nodo de un hub, las páginas Cuentas, Sesiones y Nodos muestran un botón que abre
la misma página en el hub.
Desde la línea de comandos:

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

- `mode`: `hub` (predeterminado) o `spoke`, un nodo de un hub.
- `hub`: con `spoke`, la instancia del hub al que se une este nodo, como `roadwarrior1`.
- `host`: nombre o dirección a la que se conectan los clientes. La primera vez, la página
  Configuración propone el FQDN del nodo. Es preferible un nombre propio, como
  `vpn.example.org`: véase [DNS](#dns).
- `port`: puerto UDP, de 1024 a 65535. Debe estar libre en el nodo. Redirija el puerto en su
  router hacia el nodo.
- `network`: red IPv4 privada de /16 a /28, como `10.8.0.0/24`. El hub ocupa además la red
  contigua para enlazar los nodos, aquí `10.8.1.0/24`. Ese par no debe solaparse con la red del
  clúster ni con una red del nodo, y las dos mitades deben ser privadas.
- `auth_mode`: `certificate`, o `certificate_password` para comprobar además la contraseña del
  dominio de usuarios.
- `user_domain`: el dominio de usuarios, obligatorio con `certificate_password`.
- `totp_required`: rechazar las cuentas sin autenticador. Necesita `certificate_password`.
- `expose_samba`: abrir los puertos del controlador de dominio Samba del nodo y enviar una ruta
  hacia él. Véase [Un controlador de dominio en el nodo del
  hub](#un-controlador-de-dominio-en-el-nodo-del-hub).
- `expose_ssh`: aceptar SSH de los usuarios de la VPN, en los puertos donde responde sshd.
- `full_tunnel`: solo en un hub, enviar todo el tráfico de los usuarios a Internet a través del
  hub. La página Configuración lo llama **Enviar todo el tráfico a través del hub**. Una
  solicitud sin este campo conserva el valor guardado. Véase [Todo el tráfico a través del
  hub](#todo-el-tráfico-a-través-del-hub).
- `require_post_quantum`: solo en un hub, aceptar únicamente las aplicaciones VPN que ofrecen el
  intercambio de claves poscuántico. Desactivado de forma predeterminada. La página
  Configuración lo llama **Exigir intercambio de claves poscuántico**, en la sección **Seguridad
  de la conexión**. Una solicitud sin este campo conserva el valor guardado. Véase [Exigir el
  intercambio de claves poscuántico](#exigir-el-intercambio-de-claves-poscuántico).
- `lan_access`: solo en un hub, abrir las redes de `lan_networks` a los usuarios. `false` las
  cierra y conserva la lista. `true` necesita una lista, enviada o guardada. Una solicitud sin
  este campo conserva el valor guardado. La página Configuración lo llama **Abrir la red local
  del hub a la VPN**. Véase [Redes situadas detrás del hub](#redes-situadas-detrás-del-hub).
- `lan_networks`: solo en un hub, las redes privadas situadas detrás del nodo del hub a las que
  acceden los usuarios, como `["192.168.1.0/24"]`. Una dirección suelta se guarda como /32.
  Vacío de forma predeterminada. Una solicitud sin este campo conserva la lista guardada. La
  página Configuración lo llama **Redes o direcciones a abrir**.

Una solicitud sin un campo: `full_tunnel`, `require_post_quantum`, `lan_access` y `lan_networks`
conservan su valor guardado.
`totp_required`, `expose_samba` y `expose_ssh` pasan a ser false. `user_domain` es obligatorio
con `certificate_password`: sin él, la solicitud falla con `user_domain_required`.

A qué acceden los usuarios de la VPN en un nodo:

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

Active **Exigir intercambio de claves poscuántico**, en la sección **Seguridad de la conexión**
de la página Configuración. El servidor de usuarios rechaza entonces dos tipos de cliente: una
aplicación que no ofrece `X25519MLKEM768`, y una aplicación limitada a TLS 1.2. Las aplicaciones
compiladas con OpenSSL anterior a 3.5 están en este caso, por ejemplo las de Debian 12 o Ubuntu
24.04. La aplicación rechazada no muestra ningún motivo útil, como mucho `TLS handshake failed`.
Avise a los usuarios antes de activarlo.

El cambio reinicia el hub. Todas las sesiones y el enlace de los nodos se cortan una vez y
después vuelven. Una aplicación más antigua no puede volver. Los usuarios conservan su perfil:
no envíe uno nuevo. Un guardado que no cambia el interruptor no reinicia nada. Al desactivarlo,
todas las aplicaciones pueden volver a conectarse.

Antes de activarlo, liste las conexiones que se cortarían. Ejecute este comando en el nodo del
hub:

```sh
journalctl -t ovpn-server -g "key agreement" | grep -v "key agreement: X25519MLKEM768"
```

Los clientes rechazados no aparecen en su salida, porque nunca terminan la negociación TLS.
Búsquelos después del cambio, en el mismo registro:

```sh
journalctl -t ovpn-server -g "no suitable key share|no shared cipher"
```

`no suitable key share` es una aplicación limitada a X25519. `no shared cipher` es una
aplicación limitada a TLS 1.2. El enlace de los nodos exige siempre el intercambio poscuántico,
con este interruptor o sin él.

### Un controlador de dominio en el nodo del hub

Un controlador de dominio puede ejecutarse en el mismo nodo que el hub, incluso en la dirección
principal del nodo. Con `expose_samba` activado, los usuarios acceden a él a través de la VPN, y
él ve su dirección VPN.

- Un controlador de dominio en una dirección de la tarjeta principal del nodo, la dirección
  principal o una segunda: en esa dirección solo están abiertos los puertos de Samba y el ping.
  SSH, cluster-admin en 80 y 443, 9090 y 9100 permanecen cerrados, incluso con `expose_ssh`
  activado.
- Un controlador de dominio en otra tarjeta del nodo, o en otro nodo: su dirección abre lo que
  la tabla anterior indica para un nodo. 80 y 443 están abiertos, incluido cluster-admin, y SSH
  con `expose_ssh` activado. 9090 y 9100 permanecen cerrados. Igual que antes.
- Un usuario en la oficina, en una red privada, no recibe ninguna ruta hacia el controlador de
  dominio cuando esa es también la dirección del servidor. El equipo accede a él directamente
  por la LAN. El dominio Kerberos (realm) se sigue resolviendo a través de la VPN.
- Si el router de la oficina oculta el origen de las conexiones que redirige desde Internet al
  hub, todos los usuarios parecen usuarios de la oficina. En ese caso, los usuarios de fuera no
  acceden a este controlador de dominio.
- Después de añadir un controlador de dominio, o de cambiar su dirección, vuelva a guardar la
  configuración del hub.

### Todo el tráfico a través del hub

Con `full_tunnel` activado, los usuarios acceden a Internet a través del hub. Su tráfico sale
con la dirección pública del nodo del hub. Tenga en cuenta:

- Un cambio de este ajuste cierra una vez todas las sesiones VPN. Cámbielo cuando no haya nadie
  conectado.
  - El comando `openvpn` se reconecta solo, excepto en un sistema Linux con IPv6 desactivado: se
    detiene con `Linux can't add IPv6 to interface tun0` hasta que el usuario añade la opción de
    la [guía del usuario](user-guide.md).
  - NetworkManager se reconecta sin sus rutas del túnel. Sigue apareciendo como conectado, y
    todo el tráfico sale fuera de la VPN hasta que el usuario desactiva y vuelve a activar la
    VPN.
  - Se espera lo mismo al actualizar a esta versión, en un hub que ya tiene el ajuste activado.
    No se ha probado.
- No se filtra ningún puerto hacia Internet. El spam o un ataque desde un portátil infectado
  salen con la dirección de su nodo.
- Los usuarios acceden a los nodos como antes. La LAN situada detrás del nodo del hub permanece
  cerrada, salvo que active `lan_access` con sus redes en `lan_networks`.
- Los clientes rechazan IPv6: un sitio solo IPv6 no se abre, un sitio con ambos se abre por
  IPv4.
- Las consultas DNS van al resolutor del hub. Los clientes Windows reciben además
  `block-outside-dns`. El comando `openvpn` en Linux necesita una opción más, indicada en la
  guía del usuario.
- No probado: Windows, macOS, teléfonos. NetworkManager, IPv6 incluido, no se ha probado en un
  escritorio real.

Cuando lo active o lo desactive, avise a los usuarios:

- Deben descargar un perfil nuevo. Con el ajuste activado, contiene `preresolve`, de modo que el
  cliente vuelve solo tras una interrupción prolongada. Con el ajuste desactivado, el cliente
  sigue al hub si cambia su dirección.
- Con NetworkManager, deben quitar `never-default` cuando está activado y volver a activarlo
  cuando está desactivado. De lo contrario, el tráfico sale fuera de la VPN o se pierde
  Internet. La guía del usuario indica los comandos.
- Con NetworkManager, deben desactivar y volver a activar la VPN después del cambio.

La página Configuración muestra un error cuando la salida está activada pero sus reglas no se
han podido cargar. `get-configuration` devuelve entonces `exit_state` `closed`: los usuarios
acceden a los nodos, no a Internet. Lea los registros del módulo y después vuelva a guardar la
configuración o desactive la opción. Los valores son `off`, `open`, `closed` y `unknown`, véase
[Cómo funciona la red](network.md#todo-el-tráfico-a-través-del-hub).

### Redes situadas detrás del hub

Active `lan_access` e indique en `lan_networks` las redes del nodo del hub a las que pueden
acceder los usuarios, como una impresora o un NAS. Funciona con `full_tunnel` activado o
desactivado, y en una segunda tarjeta de red del nodo. Si solo quiere la salida a Internet, deje
el acceso desactivado.

Con el acceso desactivado, el hub funciona como con una lista vacía: ninguna ruta, ninguna
regla. La lista se conserva y vuelve cuando se activa de nuevo el acceso. El acceso solo está
activado si hay una lista: `true` con una lista vacía, o sin ninguna guardada, falla con
`lan_networks_required`.

Una solicitud sin `lan_access` conserva el valor guardado. Nunca abre un acceso que se había
desactivado, aunque envíe una lista: la lista se guarda y sigue cerrada. Envíe
`lan_access: true` para abrirlo. Una solicitud con `lan_networks: []` y sin `lan_access` cierra
la LAN, como antes. Antes de este ajuste, un hub con una lista estaba abierto: después de la
actualización está activado, y un hub sin lista está desactivado. No hay que hacer nada.

Debajo de la lista, la página Configuración muestra un botón para cada red privada de las
tarjetas del nodo del hub, cuando la lista todavía no la contiene. Un clic la añade a la lista.
No se guarda nada hasta que usted guarda. En un servidor alquilado, esta red puede pertenecer al
proveedor y a otros clientes: añádala solo si en ella están sus propios dispositivos. Un nodo en
un contenedor no tiene tarjeta propia, por lo que no recibe ningún botón: escriba la red.

Para volver a una versión anterior del módulo, vacíe primero la lista. Una versión anterior no
conoce el ajuste de acceso, así que abre una lista conservada.

- Los dispositivos ven la dirección del nodo del hub, no la dirección VPN del usuario. No pueden
  distinguir a los usuarios.
- El nodo del hub y todos los nodos de este hub permanecen cerrados a través de la LAN, en todos
  los puertos. Los usuarios siguen accediendo a ellos a través de la VPN, como antes. Una
  dirección añadida más tarde a un nodo solo se rechaza después de que se reinicie la unidad VPN
  de ese nodo, o después de guardar el nodo o el hub.
- A un nodo del clúster que no es un nodo de este hub se accede como a cualquier equipo de la
  LAN, SSH incluido. Conviértalo en un nodo de este hub, o deje su red fuera de la lista.
- También se accede al router de una red listada, con su página de administración.
- Liste las redes más pequeñas que necesite, hasta una sola dirección.
- Un usuario cuya red doméstica usa las mismas direcciones que una red listada solo accede a una
  de las dos. Elija para la oficina una red que se use poco en los hogares, no `192.168.0.0/24`
  ni `192.168.1.0/24`.
- Un usuario en la oficina, en una red listada, no recibe ninguna ruta hacia esa red: el equipo
  accede a ella directamente. Lo mismo ocurre con un usuario en otra red privada de la oficina
  cuando la dirección del servidor está en una red listada. Los registros del módulo indican la
  cuenta y la ruta omitida.
- Si el router de la oficina oculta el origen de las conexiones que redirige desde Internet al
  hub, todos los usuarios parecen usuarios de la oficina y no reciben ninguna ruta hacia esa
  red.
- Un nombre de la LAN solo funciona cuando el nodo del hub lo resuelve. Con `full_tunnel`
  desactivado, los usuarios solo envían al hub los dominios de las aplicaciones: un nombre de la
  LAN bajo el dominio padre del nodo funciona, un nombre como `printer.lan` no. Use la dirección
  IP. Con `full_tunnel` activado, funciona cualquier nombre que el nodo resuelva.

Un cambio de la lista mantiene conectados a los usuarios. Una red eliminada se cierra de
inmediato, incluidas las conexiones abiertas: el hub solo acepta una respuesta de una red que
esté abierta en ese momento, por lo que un dispositivo que sigue enviando, como una cámara,
también deja de llegar a los usuarios. Una red nueva llega en la siguiente conexión de cada
usuario. Indique a los usuarios de NetworkManager que desactiven y vuelvan a activar la VPN
después de un cambio: de lo contrario, pierden sus rutas VPN en la siguiente reconexión
automática y su tráfico sale fuera de la VPN. El comando `openvpn` no necesita nada.

Un guardado falla cuando el hub no puede recargar sus reglas. En ese caso, las reglas antiguas
pueden seguir cargadas, por lo que una red eliminada puede seguir abierta. El registro indica lo
que está cargado cuando el hub puede leerlo, y `lan_state` y `exit_state` lo muestran: `open`
con el acceso desactivado o una lista vacía, o con `full_tunnel` desactivado, significa que las
reglas antiguas todavía lo aceptan. Lea los registros del módulo y después guarde de nuevo.

Antes de rellenar la lista, actualice la instancia de todos los nodos de este hub. Un nodo
publica las direcciones de su máquina para que el hub pueda rechazarlas. Mientras un nodo no las
haya publicado, la LAN permanece cerrada para todos. La salida a Internet y los nodos permanecen
abiertos.

Un nodo envía sus direcciones al nodo líder. Mientras el líder está apagado, un nodo que recibe
una dirección nueva mantiene la antigua como conocida por el hub, por lo que su dirección nueva
responde a través de la LAN. Tras una interrupción del líder, si un nodo cambió de dirección
mientras tanto, guarde la configuración del hub.

`get-configuration` devuelve `lan_access`, con valor true cuando el acceso está activado y la
lista no está vacía. `lan_networks` es la lista guardada, también cuando el acceso está
desactivado: por sí sola no indica que la LAN esté abierta. Lea `lan_access`, o `lan_state` para
las reglas cargadas. `node_networks` da las redes de los botones.

`lan_state` se lee de las reglas cargadas:

- `off`: el acceso está desactivado o la lista está vacía y ninguna regla acepta una red, o la
  instancia es un nodo de un hub. Con el acceso desactivado, los nodos que no publicaron sus
  direcciones no cuentan.
- `open`: las reglas aceptan las redes listadas. Con el acceso desactivado o una lista vacía, un
  guardado fallido dejó cargadas las reglas antiguas: guarde de nuevo.
- `closed`: el hub no pudo cargar sus reglas, o un nodo de `lan_blocked_by` no publicó sus
  direcciones. Los usuarios acceden a los nodos, no a la LAN. Lea los registros del módulo. Para
  cada nodo que se nombra, actualice su instancia, o quítelo del hub si se ha ido. Después
  vuelva a guardar la configuración del hub.
- `unknown`: el servidor está detenido, o sus reglas todavía no están cargadas.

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
`expired`, con valor true una vez que el nodo del hub la ha superado. `allow_internet` y
`allow_lan` son los permisos guardados de la cuenta, véase más abajo.

- `remove-account` revoca el certificado y cierra la sesión.
- `disable-account` cierra la sesión y rechaza todas las nuevas, en todos los modos de inicio de
  sesión. El certificado sigue siendo válido, por lo que `enable-account` devuelve el acceso con
  el mismo perfil. Una cuenta deshabilitada no puede obtener, confirmar ni restablecer un
  autenticador, ni renovar su certificado.
- `renew-account` revoca el certificado, emite uno nuevo y cierra la sesión. El autenticador y
  el historial de inicios de sesión se conservan. El perfil ya enviado deja de funcionar, así
  que envíe el nuevo. Úselo cuando se pierda un portátil pero la cuenta deba mantenerse.
- `kill-session` cierra la sesión abierta e indica al cliente que se detenga en lugar de
  reconectarse. El token de sesión también deja de funcionar, por lo que el usuario escribe de
  nuevo la contraseña y el código. Devuelve `no_session` si la cuenta no está conectada.

Cuando la sesión abierta no se puede cerrar, estas cuatro acciones fallan, de modo que usted
sabe que puede seguir abierta. `disable-account` y `renew-account` han guardado su cambio:
ejecute `kill-session` para reintentarlo. `remove-account` ha revocado el certificado pero
conserva la cuenta: ejecútelo de nuevo.

Los certificados y la lista de revocación duran 10 años, la CA 20 años. La página Estado avisa
90 días antes de que caduque la CA.

### Fecha de fin

Una cuenta puede tener una fecha de fin. Desde ese momento, la cuenta se rechaza en todos los
modos de inicio de sesión, como una cuenta deshabilitada. Sin fecha no hay límite, y las cuentas
antiguas no tienen ninguna.

```sh
api-cli run module/roadwarrior1/add-account --data '{"name": "john", "expires_at": "2027-01-01T00:00:00Z"}'
api-cli run module/roadwarrior1/set-account-expiry --data '{"name": "john", "expires_at": "2027-07-01T00:00:00Z"}'
api-cli run module/roadwarrior1/set-account-expiry --data '{"name": "john", "expires_at": ""}'
```

- `expires_at` es el primer momento de rechazo, en UTC. En ese segundo se rechaza el inicio de
  sesión. El servidor lee el reloj del nodo del hub.
- La página Cuentas pide el último día de acceso, en la zona horaria del navegador. Envía la
  medianoche con la que termina ese día.
- `set-account-expiry` necesita los dos campos. Un `expires_at` vacío elimina la fecha. Si falta
  `expires_at`, es un error y no cambia nada.
- Un valor que no sea una fecha como la anterior se rechaza con `invalid_expires_at`. Una fecha
  actual o pasada se rechaza con `expires_at_past`. Enviar la fecha ya guardada no hace nada,
  aunque sea pasada.
- Una cuenta caducada conserva su certificado y su perfil. Una fecha posterior, o ninguna fecha,
  permite que el mismo perfil vuelva a conectarse. Antes de eso,
  todavía puede habilitar o renovar una cuenta caducada, configurar su autenticador o descargar
  su perfil.
- `enable-account` no cambia la fecha. Una cuenta deshabilitada y caducada se rechaza como
  deshabilitada.

Qué ocurre con una sesión abierta:

- En la fecha de fin, el servidor cierra la sesión. El cliente lo detecta alrededor de un minuto
  después, lo intenta de nuevo y es rechazado. Durante ese minuto parece conectado, pero no pasa ningún tráfico.
- Una fecha más cercana, o una primera fecha, cierra de inmediato la sesión abierta, como
  `disable-account`. El usuario vuelve a conectarse a mano y recibe el nuevo límite. En el modo
  con contraseña, el usuario escribe de nuevo la contraseña.
- Una fecha posterior, o ninguna fecha, mantiene la sesión. Aun así, se cierra en la fecha
  antigua y después el cliente vuelve solo en alrededor de un minuto.
- Si la sesión abierta no se puede cerrar, `set-account-expiry` falla y su registro lo indica.
  La fecha se guarda, pero la sesión puede seguir abierta. Envíe la misma fecha de nuevo: vuelve
  a intentar cerrar la sesión. Sin un fallo así, enviar de nuevo la misma fecha no hace nada.
- Una fecha de fin que el servidor no puede leer rechaza la cuenta, con `error` en el historial
  de inicios de sesión. Esto ocurre si `expires_at` se cambió a mano en `accounts.json`, y
  entonces `list-accounts` muestra la cuenta como caducada. Defina una fecha nueva con
  `set-account-expiry`.

### Internet y red local por cuenta

Cada cuenta tiene dos permisos. `allow_internet` le permite salir a Internet a través del hub.
`allow_lan` le permite acceder a las redes situadas detrás del hub. Ambos están activados en una
cuenta nueva, y en todas las cuentas creadas antes de que existieran estos permisos.

```sh
api-cli run module/roadwarrior1/add-account --data '{"name": "john", "allow_internet": false}'
api-cli run module/roadwarrior1/set-account-rights --data '{"name": "john", "allow_internet": true, "allow_lan": false}'
```

- `add-account` admite ambos campos como opción. Un campo ausente concede el permiso.
- `set-account-rights` necesita los tres campos. Un campo ausente es un error y no cambia nada.
  Una cuenta desconocida falla con `account_not_found`.
- Los ajustes del hub siguen siendo los interruptores principales. Un permiso no da nada
  mientras `full_tunnel` o `lan_access` estén desactivados. El permiso se conserva y funciona
  cuando se vuelve a activar el ajuste.
- `list-accounts` devuelve los permisos guardados, sea cual sea la configuración del hub.
- Un valor distinto de `true` o `false`, escrito a mano en `accounts.json`, no concede ningún
  permiso. El módulo lo anota en el registro. `set-account-rights` vuelve a escribir un valor
  limpio.

Qué hace un cambio en una sesión abierta:

- Un permiso retirado cierra el acceso de inmediato y cierra la sesión de esa cuenta. Los demás
  usuarios siguen conectados. El usuario vuelve a conectarse a mano. En el modo con contraseña,
  el usuario escribe de nuevo la contraseña. Esto ocurre también cuando el ajuste del hub está
  desactivado.
- Un permiso concedido mantiene la sesión. Funciona en la siguiente conexión: el usuario
  desactiva y vuelve a activar la VPN.
- Si la sesión no se puede cerrar, `set-account-rights` falla y su registro lo indica. Los
  permisos se guardan. Envíe los mismos valores de nuevo: esta vez cierra la sesión, si la
  cuenta sigue sin tener el permiso. Sin un fallo así, enviar de nuevo los mismos valores no
  cierra la sesión de nadie. También vuelven a escribir los permisos para el servidor.
- Funciona también con el servidor detenido o todavía arrancando: entonces no hay ninguna sesión
  abierta.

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

Si el hub no puede leer o aplicar los permisos en un inicio de sesión, la cuenta solo accede a
los nodos, y el registro del servidor indica el motivo. Si el hub no puede saber si la dirección
VPN conserva todavía un permiso de su último usuario, rechaza el inicio de sesión con `error` en
el historial de inicios de sesión.

Los permisos están en `accounts.json`, por lo que la copia de seguridad, una restauración, una
clonación y un traslado los conservan. Volver a una versión que no los tiene devuelve ambos
permisos a todas las cuentas.

### Perfil

En la página Cuentas, **Descargar perfil** entrega `NAME@HOST.ovpn`. **Descargar archivo ZIP**
entrega un zip con el mismo perfil, las claves en archivos separados (`ca.crt`, `NAME.crt`,
`NAME.key`, `tls-crypt.key`) y un segundo perfil, `NAME@HOST-separate-files.ovpn`, que apunta a
ellos. Use el archivo comprimido para un cliente que pida cada archivo por separado, como la
configuración de red de GNOME.

El perfil contiene la CA, el certificado y la clave del cliente, y la clave tls-crypt. Las rutas
y los ajustes DNS no están en él: el servidor los envía en cada conexión. En el modo con
contraseña pide el nombre de usuario y la contraseña. El código del autenticador no está en el
perfil: el servidor lo pide cuando la cuenta tiene uno, de modo que el perfil sigue funcionando
cuando se configura un autenticador más adelante.

En el modo de certificado, el perfil por sí solo da acceso. Envíelo por un canal seguro.
Entregue al usuario la [guía del usuario](user-guide.md) junto con él.

Desde la línea de comandos:

```sh
api-cli run module/roadwarrior1/download-client-config --data '{"name": "john"}'
```

`download-client-config` y `enroll-totp` cifran su salida para el navegador que envía una
`public_key`, como hace la interfaz. El core conserva la salida de las tareas en Redis durante
algunas horas, y allí solo llega texto cifrado. Sin `public_key`, la salida está en texto plano
y Redis la replica a todos los nodos, con la clave del cliente o el secreto TOTP. Use esta forma
solo para resolver problemas.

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
api-cli run module/roadwarrior1/get-login-history --data '{"name": "john"}'
api-cli run module/roadwarrior1/get-login-history --data '{}'
```

Tres campos opcionales acotan y protegen el resultado:

- `from`: primer segundo del período, en segundos desde 1970. Un evento en ese instante se
  devuelve.
- `to`: fin del período, en segundos desde 1970. Un evento en ese instante no se devuelve.
- `public_key`: clave RSA-OAEP SPKI en base64. La salida es entonces solo `sealed`, con
  `encoding` con el valor `gzip`: el historial se comprime con gzip y después se cifra. En él no
  se puede leer ningún nombre ni dirección.

```sh
api-cli run module/roadwarrior1/get-login-history --data '{"name": "john", "from": 1767225600, "to": 1769904000}'
```

Devuelve los inicios de sesión, los cierres de sesión y los intentos rechazados, los más
recientes primero. Un cierre de sesión incluye la duración de la sesión y el tráfico. Un rechazo
incluye un motivo: `wrong_password`, `wrong_code`, `challenge_expired`, `code_reused`,
`account_disabled`, `account_expired`, `totp_not_enrolled`, `certificate_mismatch` o `error`.

Estos errores terminan la acción: `invalid_period` cuando `from` no es inferior a `to`,
`invalid_public_key` para una clave que no es una clave RSA de 2048 bits o más,
`server_not_running` con una clave mientras el servidor está detenido, y `history_too_large`
cuando el resultado sellado supera 7.5 MB de gzip. No se recorta nada en silencio: elija un
período más corto. Un fallo al leer el historial también hace fallar la acción. Sin clave, un
servidor detenido da una lista vacía.

Sin `public_key`, el historial en claro permanece en Redis durante horas, así que use esta forma
solo para resolver problemas como root.

El historial conserva un año de eventos. Una instancia con mucha actividad conserva menos:
cuando el archivo supera 32 MB, solo quedan los últimos 100000 eventos.

El botón **Descargar el historial de inicios de sesión** de la página Cuentas abre una ventana
para elegir el período. Empieza con los últimos 30 días, hoy incluido, y no se descarga nada
hasta que hace clic en **Descargar JSON**. Ambos días se incluyen completos, en la zona horaria
del navegador. Borre una fecha para dejar ese extremo abierto. Con las dos fechas vacías,
obtiene todo lo que conserva el servidor: un año como máximo, y menos en un servidor con mucha
actividad. Si el resultado es demasiado grande, la ventana muestra un mensaje junto a las
fechas: elija un período más corto e inténtelo de nuevo. La descarga se cifra de la misma forma,
y el archivo JSON no cambia. La ventana de una cuenta tiene su propio filtro de fechas y no
cambia.

### Bloquear las direcciones que intentan adivinar contraseñas

CrowdSec puede leer los inicios de sesión rechazados del hub. En el nodo del hub, instale el
módulo CrowdSec y habilite la colección `pserranoa/openvpn`. Bloquea una dirección IPv4 después
de unos pocos rechazos en poco tiempo.

Solo cuentan una contraseña incorrecta, un código incorrecto y un certificado de otro usuario.
Una cuenta deshabilitada o caducada no cuenta. Para ver estas líneas:

```sh
journalctl -t ovpn-server -g "TLS Auth Error: ovpn-auth"
```

La colección cuenta además los paquetes enviados sin la clave del servidor, `tls-crypt
unwrapping failed`. Su dirección de origen se puede falsificar, así que añada sus direcciones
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

La VPN nunca resuelve el nombre de host del servidor VPN, de modo que un cliente
siempre puede reconectarse, salvo que `full_tunnel` esté activado: en ese caso, el cliente
consulta todos los nombres a través de la VPN. Un perfil creado con `full_tunnel` activado
resuelve el nombre de host antes de conectarse, así que no necesita el resolutor de la VPN para
volver.
Use un nombre dedicado para él, como `vpn.example.org`. Si es el FQDN del nodo, cluster-admin en
ese nombre queda fuera del túnel.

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
grupo.

Un inicio de sesión de red antes de la sesión, para un usuario nuevo o una contraseña caducada,
necesita que la VPN esté activa antes de que Windows pida la contraseña. Solo el modo
`certificate` lo permite, con el perfil iniciado por el servicio de OpenVPN. No se ha probado la
unión de un equipo al dominio a través de la VPN.

## Copia de seguridad, restauración, clonación y traslado

La copia de seguridad contiene la configuración, la PKI con la lista de revocación, las cuentas
con su fecha de fin y sus permisos, los secretos de los autenticadores, los códigos usados, el
historial de inicios de sesión y la dirección VPN de cada cuenta. Un nodo de un hub conserva
además su clave de enlace y su certificado. El acceso a las redes situadas detrás del hub y su
lista se conservan, activado o desactivado.

Una restauración, una clonación o un traslado vuelven a ejecutar `configure-module` con la
configuración guardada. Crea el tun, la zona del cortafuegos y, en un hub, el puerto público en
el nodo de destino. La CA es la misma, por lo que los perfiles ya enviados siguen siendo
válidos. Apuntan al nombre de host antiguo hasta que ese nombre apunte al nuevo nodo.

En el mismo nodo que la instancia original, la copia no puede usar el mismo puerto y la misma
red. Permanece detenida y anota el conflicto en el registro. Cuando se elimina la original, la
copia arranca sola: así termina una restauración o un traslado con "replace". Tras una clonación
simple, elimine la original o cambie la configuración de la copia.

Una clonación de un nodo de un hub no reutiliza la unión de su original: únalo de nuevo. Un nodo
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

Un usuario se conecta pero no puede abrir una aplicación:

- Siga las comprobaciones de la [guía del usuario](user-guide.md#comprobar-la-conexión).
- En Linux con NetworkManager, compruebe que la conexión usa la VPN solo para sus propias redes
  cuando `full_tunnel` está desactivado, y para todo el tráfico cuando está activado.
- Compruebe que la ruta de la aplicación permite la red VPN, o permite a todos.

Un usuario sigue conectado después de un cambio de `full_tunnel`, la web funciona pero las
aplicaciones de la empresa no: en Linux con NetworkManager, la VPN perdió sus rutas y el tráfico
sale fuera de la VPN. Desactívela y vuelva a activarla. Un reinicio del hub provoca lo mismo
solo si la cuenta recibe otra dirección VPN, lo que es poco frecuente: véase [Direcciones VPN
estables](network.md#direcciones-vpn-estables).

Un usuario sigue conectado después de una interrupción prolongada del hub y no funciona nada, ni
siquiera la web: en Linux con NetworkManager y un nombre de host en el perfil, la VPN está
bloqueada. Desactívela y vuelva a activarla.

Un usuario de Linux del comando `openvpn` no puede conectarse después de activar `full_tunnel`,
con `Linux can't add IPv6 to interface tun0`: IPv6 está desactivado en ese sistema. El usuario
añade la opción de la [guía del usuario](user-guide.md#linux-con-el-comando-openvpn).

Un usuario no puede conectarse después de activar **Exigir intercambio de claves poscuántico**,
con `TLS handshake failed` en la aplicación: la aplicación puede ser demasiado antigua, o la red
puede bloquear la VPN. El registro del hub contiene `no suitable key share` o `no shared cipher`
cuando la aplicación es demasiado antigua. En ese caso, el usuario actualiza la aplicación, o
usted desactiva el interruptor. Sin esas líneas, examine primero la red y el servidor. Véase
[Exigir el intercambio de claves poscuántico](#exigir-el-intercambio-de-claves-poscuántico).

Un nodo muestra su enlace caído en la página Nodos: compruebe que el hub está en ejecución y que
la VPN del clúster entre ambos nodos funciona.

cluster-admin responde 403: su ruta solo permite la red VPN, y usted está fuera de la VPN o la
VPN está caída. Conecte la VPN, o vuelva a abrir la ruta por SSH en el líder con el comando de
[Reservar cluster-admin para la VPN](#reservar-cluster-admin-para-la-vpn).
