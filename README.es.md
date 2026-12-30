# ns8-roadwarrior

[English](README.md) · [Français](README.fr.md) · **Español** · [Italiano](README.it.md) · [Deutsch](README.de.md)

Servidor OpenVPN road warrior para [NethServer 8](https://github.com/NethServer/ns8-core).
Los usuarios remotos acceden al clúster desde cualquier lugar: a las aplicaciones web de todos
los nodos a través de Traefik y, cuando un nodo lo permite, a sus recursos compartidos Samba y a
su SSH. Una aplicación web puede permanecer cerrada a Internet y abierta solo a los usuarios de
la VPN.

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

Los usuarios se conectan a un nodo, el hub. Los demás nodos se unen al hub y se accede a ellos
de la misma forma. De forma predeterminada, solo el tráfico hacia el clúster pasa por el túnel:
Internet y la red doméstica del usuario quedan fuera. Con `full_tunnel` activado, el tráfico de
Internet de los usuarios también pasa por el hub y sale con la dirección del nodo del hub. Con
`lan_access` activado, los usuarios también acceden a las redes de `lan_networks` situadas
detrás del nodo del hub, como una impresora o un NAS.

Cada cuenta recibe un certificado en un perfil `.ovpn`. En el modo con contraseña, el usuario
escribe además la contraseña del dominio de usuarios, y un código de una aplicación de
autenticación cuando la cuenta tiene una. Una cuenta puede tener una fecha de fin: desde ese
momento se rechaza y su sesión abierta se cierra. A cada cuenta se le puede impedir el acceso a
Internet o a la red local del hub, y sigue accediendo a las aplicaciones.

## Documentación

- [Guía del administrador](docs/es/admin-guide.md): para el administrador de NS8. Instalación, hub
  y nodos, configuración, cuentas, autenticador, DNS, cluster-admin, copia de seguridad,
  resolución de problemas.
- [Guía del usuario](docs/es/user-guide.md): para los usuarios de la VPN. Instalar el cliente en
  Windows, Linux, macOS o un teléfono, importar el archivo `.ovpn`, conectarse, comprobar.
- [Cómo funciona la red](docs/es/network.md): para los desarrolladores del módulo. El recorrido de
  un paquete, el inicio de sesión, las reglas del cortafuegos, el DNS, el hub y sus nodos.

## Inicio rápido

El módulo necesita NethServer 8 con core 3.26.0 o posterior, sobre Rocky Linux 9 o Debian 13.

```sh
add-module ghcr.io/stephdl/roadwarrior:latest 1
```

La salida del comando devuelve el nombre de la instancia, por ejemplo `roadwarrior1`. Después,
rellene la página Configuración, o bien:

```sh
api-cli run module/roadwarrior1/configure-module --data '{"host": "vpn.example.org", "port": 1194, "network": "10.8.0.0/24", "auth_mode": "certificate"}'
```

Abra el puerto UDP en su router, hacia el nodo. Cree una cuenta en la página Cuentas, descargue
su perfil y entrégueselo al usuario junto con la [guía del usuario](docs/es/user-guide.md).

## Limitaciones conocidas

- Una instancia por nodo. Sus usuarios se conectan a un solo hub por cada VPN.
- La VPN solo llega a los nodos. El acceso a Internet necesita `full_tunnel` activado, y la LAN
  del nodo del hub necesita `lan_access` activado con una red en `lan_networks`. Nunca se llega
  a la LAN situada detrás de otro nodo.
- Los dispositivos de la LAN ven la dirección del nodo del hub, no la del usuario. A un nodo del
  clúster que no es un nodo de este hub se accede como a cualquier equipo de la LAN, SSH
  incluido.
- Solo IPv4. Con `full_tunnel` activado, los clientes rechazan IPv6, por lo que este no sale
  fuera del túnel.
- Después de activar `full_tunnel`, entregue un perfil nuevo a cada usuario. Con el antiguo, la VPN
  no se reconecta por sí sola tras una interrupción prolongada del servidor. Con NetworkManager,
  puede quedarse bloqueada incluso con el perfil nuevo: el usuario desactiva y vuelve a activar la
  VPN.
- Una sesión de NetworkManager abierta mientras cambia `full_tunnel`, `lan_access` o
  `lan_networks` pierde sus rutas del túnel, de inmediato con `full_tunnel`, en la siguiente
  reconexión con los otros dos: el usuario desactiva y vuelve a activar la VPN.
- `host`, `port`, `network` y `auth_mode` no se pueden cambiar mientras existan cuentas.
- El autenticador lo configura el administrador, junto con el usuario, desde la página Cuentas.
- En el modo de certificado, el perfil por sí solo da acceso. Envíelo por un canal seguro.

## Pruebas

Las pruebas unitarias de [tests/unit/](tests/unit/) comprueban la lógica del módulo en unos
segundos. Solo necesitan podman, y la CI las ejecuta antes de cada construcción de la imagen:

```sh
tests/unit/run.sh
```

`tests/unit/run.sh ui` ejecuta solo las pruebas del código del navegador, `server` las de los
scripts del servidor, y `shell` ejecuta shellcheck.

Las pruebas de Robot Framework de [tests/](tests/) instalan el módulo y después conectan
clientes OpenVPN reales desde el nodo: modo de certificado, modo con contraseña y autenticador,
copia de seguridad y restauración. Una batería de pruebas de la interfaz toma capturas de
pantalla. La última batería elimina el módulo.

La CI las ejecuta en una máquina virtual QEMU con el flujo de trabajo compartido de
[ns8-github-actions](https://github.com/NethServer/ns8-github-actions), después de cada
construcción de la imagen.

## Traducciones

La interfaz está traducida al inglés, francés, italiano, alemán, español, portugués y euskera,
en `ui/public/i18n/<lang>/translation.json`. Este README y las páginas de `docs/` están
traducidos al francés, español, italiano y alemán, en `README.<lang>.md` y `docs/<lang>/`.
