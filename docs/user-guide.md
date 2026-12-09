# User guide

This guide is for the people who use the VPN to reach the apps of their company from home or on
the road. Your administrator gives you a `.ovpn` file, like `john@vpn.example.org.ovpn`, and tells
you if you also need your password and an authenticator app.

## What the VPN does

```mermaid
flowchart LR
    L["Your computer<br/>or phone"] -- "VPN tunnel" --> C["Company servers<br/>web apps, shares"]
    L -- "as usual, outside the VPN" --> I["Internet, your home network"]
```

The VPN carries only the traffic to the company servers. Your web browsing, your printer and the
rest of your home network stay outside the tunnel, as without the VPN.

The `.ovpn` file is your key. Keep it private, do not send it by email to anyone. If you lose the
computer that holds it, tell your administrator: they will block it and give you a new one.

## Install the client and import the file

Use an OpenVPN client of version 2.6 or newer. An older one connects, but may not find the
company names.

### Windows

With **OpenVPN Connect**, from [openvpn.net/client](https://openvpn.net/client/):

1. Install it and open it.
2. Choose **Import Profile**, then **Upload File**, and pick your `.ovpn` file.
3. Click **Connect**.

Or with **OpenVPN GUI**, the community client, from
[openvpn.net/community-downloads](https://openvpn.net/community-downloads/):

1. Install it. An icon with a padlock shows in the notification area, next to the clock.
2. Right click the icon, choose **Import file**, and pick your `.ovpn` file. You can also copy the
   file to `C:\Users\<you>\OpenVPN\config\`.
3. Right click the icon, then **Connect**. The icon turns green when the VPN is up.

### Linux with NetworkManager

Most desktops, like GNOME or KDE, use NetworkManager. Install its OpenVPN plugin first:

```sh
sudo dnf install NetworkManager-openvpn-gnome        # Fedora, Rocky Linux
sudo apt install network-manager-openvpn-gnome       # Debian, Ubuntu
```

Import the file:

```sh
nmcli connection import type openvpn file john@vpn.example.org.ovpn
```

Then tell NetworkManager to send only the company traffic into the VPN. Without this, it sends
everything there and you lose the Internet:

```sh
nmcli connection modify "john@vpn.example.org" ipv4.never-default yes ipv6.never-default yes
```

In the graphical settings, the same option is **Use this connection only for resources on its
network**, in the IPv4 and IPv6 tabs of the connection.

Connect from the network menu of the desktop, or with:

```sh
nmcli connection up "john@vpn.example.org" --ask
```

If the GNOME settings refuse the file, ask your administrator for the archive. It holds the same
profile with the keys as separate files: import `john@vpn.example.org-separate-files.ovpn`,
after unzipping it.

### Linux with the openvpn command

The `openvpn` command does not set the company DNS by itself. Use the systemd-resolved helper of
your distribution. On Debian and Ubuntu it comes with the package `openvpn-systemd-resolved`:

```sh
sudo openvpn --config john@vpn.example.org.ovpn --script-security 2 \
  --up /etc/openvpn/update-systemd-resolved --down /etc/openvpn/update-systemd-resolved --down-pre
```

Stop the VPN with Ctrl+C.

### macOS

With **Tunnelblick**, from [tunnelblick.net](https://tunnelblick.net/):

1. Install it.
2. Double click your `.ovpn` file. Tunnelblick asks to install the configuration. Choose **Only
   Me**.
3. Click the Tunnelblick icon in the menu bar, then **Connect john@vpn.example.org**.

Or with **OpenVPN Connect**, from [openvpn.net/client](https://openvpn.net/client/), as on
Windows.

### Phones and tablets

Install **OpenVPN Connect** from the App Store or Google Play. Send the `.ovpn` file to the phone
in a safe way, then open it with OpenVPN Connect, or import it from the app with **Upload File**.

## Log in

With a certificate only, the client connects at once.

With a password, the client asks for your user name and the password of your company account.
Use your user name, like `john`, not your email address.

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

When your account has an authenticator, a second window asks for the **Authenticator code**.
Open your authenticator app and type the 6 digits it shows for the VPN. You have 3 minutes. A
wrong code sends you back to the password.

Do not add the code after the password: the client asks for it in its own window.

Once connected, a short network cut does not ask you again, for 12 hours.

To set up the authenticator app, your administrator shows you a QR code on their screen. Scan it
with an app like FreeOTP, Aegis or Google Authenticator, then read them the code it shows.

## Check the connection

Once connected, open an app of the company in your browser, with its usual address. If it opens,
the VPN works.

If it does not open, check that its name goes through the VPN. Replace `app.example.org` with the
address of the app:

```sh
nslookup app.example.org            # Windows, macOS
resolvectl query app.example.org    # Linux
```

The answer should be a private address, like `10.8.1.2`. A public address means the computer does
not use the VPN DNS. Then:

1. Disconnect and connect again.
2. Flush the DNS cache: `ipconfig /flushdns` on Windows, `resolvectl flush-caches` on Linux,
   `sudo dscacheutil -flushcache` on macOS.
3. Check that your browser does not use its own secure DNS, often in the privacy settings.
4. On Linux, check that you use NetworkManager or the systemd-resolved helper, as above.

## When it fails

| You see | Do |
| --- | --- |
| The client never connects, it retries | Check your Internet. Your network may block UDP: try another one, or tell your administrator |
| Authentication failed | Check your user name and password. Your account may be disabled: ask your administrator |
| The code is refused | Check the time of your phone: it must be on time. Use a new code, each one works once |
| Connected, but no Internet | On Linux, set the option of NetworkManager above |
| Connected, but the app does not open | Follow the checks above |

Give your administrator the time of the failure: they see the reason in your login history.
