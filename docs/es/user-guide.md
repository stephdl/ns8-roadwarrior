# Guía del usuario

[English](../user-guide.md) · [Français](../fr/user-guide.md) · **Español** · [Italiano](../it/user-guide.md) · [Deutsch](../de/user-guide.md)

Esta guía es para las personas que usan la VPN para acceder a las aplicaciones de su empresa
desde casa o cuando están de viaje. Su administrador le entrega un archivo `.ovpn`, como
`john@vpn.example.org.ovpn`, y le indica si además necesita su contraseña y una aplicación de
autenticación. También le indica si todo su tráfico pasa por la VPN.

## Qué hace la VPN

```mermaid
flowchart LR
    L["Your computer<br/>or phone"] -- "VPN tunnel" --> C["Company servers<br/>web apps, shares"]
    L -- "as usual, outside the VPN" --> I["Internet, your home network"]
```

De forma predeterminada, la VPN solo transporta el tráfico hacia los servidores de la empresa.
Su navegación web, su impresora y el resto de su red doméstica quedan fuera del túnel, igual que
sin la VPN.

Su administrador también puede enviar todo su tráfico a través de la VPN. En ese caso, su
navegación web sale desde el servidor de la empresa y sus consultas DNS van al resolutor de la
empresa. El comando `openvpn` en Linux necesita una opción más para el DNS, véase más abajo. Los
sitios que solo tienen una dirección IPv6 no se abren, y los sitios que tienen ambas se abren
por IPv4. Su impresora y su red doméstica quedan fuera del túnel.

Su administrador también puede mantener su tráfico de Internet fuera de la VPN, aunque los demás
lo envíen a través de ella. En ese caso, actúe como cuando solo el tráfico de la empresa pasa
por la VPN: en Linux con NetworkManager, active la opción `never-default` que se muestra más
abajo, o no tendrá Internet mientras la VPN esté activada. Si su administrador cambia esto para
usted, la VPN se detiene. Cambie la opción y vuelva a conectarse.

Cuando su administrador activa o desactiva esta función:

- descargue de nuevo su perfil;
- en Linux con NetworkManager, cambie la opción `never-default` como se muestra más abajo y
  después desactive y vuelva a activar la VPN. De lo contrario, su tráfico sale fuera de la VPN.

Con todo el tráfico dentro de la VPN, no se han probado: Windows, macOS, teléfonos y tabletas.
NetworkManager no se ha probado en un escritorio real. Avise a su administrador si un sitio o
una aplicación de la empresa no se abre.

Su administrador también puede abrir algunas redes de la empresa, como una impresora o un NAS.
Si su red doméstica usa las mismas direcciones que una de ellas, solo accederá a una de las dos.
Cuando su administrador cambie estas redes y usted use Linux con NetworkManager, desactive y
vuelva a activar la VPN. De lo contrario, más tarde su tráfico puede salir fuera de la VPN.

El archivo `.ovpn` es su llave. Manténgalo en privado y no lo envíe por correo electrónico a
nadie. Si pierde el equipo que lo contiene, avise a su administrador: lo bloqueará y le dará uno
nuevo.

## Instalar el cliente e importar el archivo

Use un cliente OpenVPN de la versión 2.6 o posterior. Uno más antiguo se conecta, pero puede que
no encuentre los nombres de la empresa.

### Windows

Con **OpenVPN Connect**, desde [openvpn.net/client](https://openvpn.net/client/):

1. Instálelo y ábralo.
2. Elija **Import Profile** (importar perfil), después **Upload File** (cargar archivo) y
   seleccione su archivo `.ovpn`.
3. Haga clic en **Connect** (conectar).

O con **OpenVPN GUI**, el cliente de la comunidad, desde
[openvpn.net/community-downloads](https://openvpn.net/community-downloads/):

1. Instálelo. En el área de notificación, junto al reloj, aparece un icono con un candado.
2. Haga clic con el botón derecho en el icono, elija **Import file** (importar archivo) y
   seleccione su archivo `.ovpn`. También puede copiar el archivo en
   `C:\Users\<you>\OpenVPN\config\`.
3. Haga clic con el botón derecho en el icono y después en **Conectar**. El icono se pone verde
   cuando la VPN está activa.

### Linux con NetworkManager

La mayoría de los escritorios, como GNOME o KDE, usan NetworkManager. Instale primero su
complemento OpenVPN:

```sh
sudo dnf install NetworkManager-openvpn-gnome        # Fedora, Rocky Linux
sudo apt install network-manager-openvpn-gnome       # Debian, Ubuntu
```

Importe el archivo:

```sh
nmcli connection import type openvpn file john@vpn.example.org.ovpn
```

Si solo el tráfico de la empresa pasa por la VPN, indique a NetworkManager que deje el resto
fuera. Esto también es válido cuando su administrador mantiene su propio tráfico de Internet
fuera de la VPN. Sin ello, envía todo a la VPN y usted se queda sin Internet:

```sh
nmcli connection modify "john@vpn.example.org" ipv4.never-default yes ipv6.never-default yes
```

En la configuración gráfica, la misma opción es **Usar esta conexión sólo para los recursos en
su red**, en las pestañas IPv4 e IPv6 de la conexión.

Si todo su tráfico pasa por la VPN, no active esta opción. Si la había activado antes,
desactívela, o su tráfico saldrá fuera de la VPN. Cuando su administrador vuelva a desactivar el
envío de todo el tráfico, actívela de nuevo:

```sh
nmcli connection modify "john@vpn.example.org" ipv4.never-default no ipv6.never-default no
```

Conéctese desde el menú de red del escritorio, o con:

```sh
nmcli connection up "john@vpn.example.org" --ask
```

Después de que su administrador cambie el ajuste, NetworkManager muestra la VPN como conectada,
pero las aplicaciones de la empresa no se abren y su tráfico sale fuera de la VPN. Tras una
interrupción prolongada del servidor VPN, también puede seguir conectada sin que nada funcione.
En ambos casos, desactive y vuelva a activar la VPN.

Si la configuración de GNOME rechaza el archivo, pida el archivo comprimido a su administrador.
Contiene el mismo perfil con las claves en archivos separados: importe
`john@vpn.example.org-separate-files.ovpn` después de descomprimirlo.

### Linux con el comando openvpn

El comando `openvpn` no configura por sí solo el DNS de la empresa. Use el script auxiliar de
systemd-resolved de su distribución. En Debian y Ubuntu viene con el paquete
`openvpn-systemd-resolved`:

```sh
sudo openvpn --config john@vpn.example.org.ovpn --script-security 2 \
  --up /etc/openvpn/update-systemd-resolved --down /etc/openvpn/update-systemd-resolved --down-pre
```

Detenga la VPN con Ctrl+C.

Si todo su tráfico pasa por la VPN, añada además `--dhcp-option DOMAIN-ROUTE .` al comando. Sin
ello, systemd-resolved puede seguir consultando sus otros resolutores.

Si IPv6 está desactivado en su sistema Linux, el comando se detiene con `Linux can't add IPv6 to
interface tun0` cuando todo su tráfico pasa por la VPN. Añada esta opción al comando:

```sh
--pull-filter ignore ifconfig-ipv6
```

Quite esta opción si vuelve a activar IPv6: con ella, su tráfico IPv6 sale fuera de la VPN.

Tras una interrupción prolongada del servidor VPN, el comando vuelve a conectarse solo. Con todo
su tráfico dentro de la VPN, esto necesita un perfil descargado después de que su administrador
activara la opción.

### macOS

Con **Tunnelblick**, desde [tunnelblick.net](https://tunnelblick.net/):

1. Instálelo.
2. Haga doble clic en su archivo `.ovpn`. Tunnelblick pide instalar la configuración. Elija
   **Sólo Yo**.
3. Haga clic en el icono de Tunnelblick de la barra de menús y después en **Conectar
   john@vpn.example.org**.

O con **OpenVPN Connect**, desde [openvpn.net/client](https://openvpn.net/client/), igual que en
Windows.

### Teléfonos y tabletas

Instale **OpenVPN Connect** desde App Store o Google Play. Envíe el archivo `.ovpn` al teléfono
de forma segura y después ábralo con OpenVPN Connect, o impórtelo desde la aplicación con
**Upload File** (cargar archivo).

## Iniciar sesión

Solo con certificado, el cliente se conecta de inmediato.

Con contraseña, el cliente pide su nombre de usuario y la contraseña de su cuenta de la empresa.
Use su nombre de usuario, como `john`, no su dirección de correo electrónico.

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

Cuando su cuenta tiene un autenticador, una segunda ventana pide el **Authenticator code**
(código del autenticador). Abra su aplicación de autenticación y escriba los 6 dígitos que
muestra para la VPN. Tiene 3 minutos. Un código incorrecto le devuelve a la contraseña.

No añada el código detrás de la contraseña: el cliente lo pide en su propia ventana.

Una vez conectado, durante 12 horas no se le vuelve a pedir tras un corte breve de la red.

Para configurar la aplicación de autenticación, su administrador le muestra un código QR en su
pantalla. Escanéelo con una aplicación como FreeOTP, Aegis o Google Authenticator y después
léale el código que muestra.

## Comprobar la conexión

Una vez conectado, abra una aplicación de la empresa en su navegador, con su dirección habitual.
Si se abre, la VPN funciona.

Si no se abre, compruebe que su nombre pasa por la VPN. Sustituya `app.example.org` por la
dirección de la aplicación:

```sh
nslookup app.example.org            # Windows, macOS
resolvectl query app.example.org    # Linux
```

La respuesta debe ser una dirección privada, como `10.8.1.2`. Una dirección pública significa
que el equipo no usa el DNS de la VPN. En ese caso:

1. Desconéctese y vuelva a conectarse.
2. Vacíe la caché DNS: `ipconfig /flushdns` en Windows, `resolvectl flush-caches` en Linux,
   `sudo dscacheutil -flushcache` en macOS.
3. Compruebe que su navegador no usa su propio DNS seguro, a menudo en los ajustes de
   privacidad.
4. En Linux, compruebe que usa NetworkManager o el script auxiliar de systemd-resolved, como se
   explica más arriba.

## Cuando falla

| Lo que ve | Qué hacer |
| --- | --- |
| El cliente nunca se conecta y lo reintenta | Compruebe su Internet. Su red puede bloquear UDP: pruebe con otra, o avise a su administrador |
| Fallo de autenticación | Compruebe su nombre de usuario y su contraseña. Su cuenta puede estar deshabilitada o caducada: pregunte a su administrador |
| El código se rechaza | Compruebe la hora de su teléfono: debe ser exacta. Use un código nuevo: cada uno sirve una sola vez |
| Conectado, pero sin Internet | En Linux, si solo el tráfico de la empresa pasa por la VPN, o su tráfico de Internet queda fuera de ella, active la opción de NetworkManager descrita más arriba |
| Conectado, pero el tráfico sale fuera de la VPN | En Linux, si todo su tráfico pasa por la VPN, quite la opción de NetworkManager descrita más arriba |
| Tras un cambio del ajuste, la web funciona pero las aplicaciones de la empresa no se abren | Su tráfico sale fuera de la VPN. Desactive y vuelva a activar la VPN |
| Una impresora o un NAS de la empresa no responde | Su red doméstica puede usar las mismas direcciones. Avise a su administrador |
| Tras una interrupción, nada funciona | Desactive y vuelva a activar la VPN. Con todo el tráfico dentro de la VPN, descargue de nuevo su perfil |
| `Linux can't add IPv6 to interface tun0` | IPv6 está desactivado en su sistema: añada la opción del comando openvpn descrita más arriba |
| `TLS handshake failed` | Su red puede bloquear la VPN, o el servidor no responde: pruebe con otra red. Si sigue fallando, su aplicación VPN puede ser demasiado antigua para esta VPN: actualícela. Si no, pregunte a su administrador |
| Conectado, pero la aplicación no se abre | Siga las comprobaciones anteriores |

Indique a su administrador la hora del fallo: él ve el motivo en su historial de inicios de
sesión.
