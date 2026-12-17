# Raspberry Pi lab router

`pi/natlab` turns a Raspberry Pi 4 into a Wi-Fi test router whose IP configuration is a setting. The Pi's Ethernet port is the uplink to the home router, and its built-in Wi-Fi is the test network (SSID `natlab`). It is one script: copy it to the Pi, install, set modes, and clean it off again.

## What you need

- A Raspberry Pi 4 with a 5.1 V 3 A USB-C power supply.
- A microSD card of 16 GB or more, and a card reader for the Mac.
- An Ethernet cable to the home router. The home network should have native IPv6.

## 1. Flash Raspberry Pi OS Lite

Install [Raspberry Pi Imager](https://www.raspberrypi.com/software/) on the Mac. Raspberry Pi's [getting started guide](https://www.raspberrypi.com/documentation/computers/getting-started.html) covers it in detail. In Imager:

1. **Device:** Raspberry Pi 4.
2. **OS:** Raspberry Pi OS (other), then **Raspberry Pi OS Lite (64-bit)**.
3. **Storage:** the microSD card.
4. **Customisation:**
   - **Hostname:** your choice, for example `natlab`. The commands below write it as `<host>`; the Mac reaches the Pi as `<host>.local`.
   - **Username and password:** your choice. The commands below write the username as `<user>`.
   - **Locale and time zone:** yours.
   - **Wi-Fi:** leave it unset. The lab takes over the Wi-Fi, so the Pi must reach the network by Ethernet.
   - **SSH:** turn it on, with public-key authentication. Paste your Mac's public key (`cat ~/.ssh/id_ed25519.pub`).
5. Write the card.

## 2. First boot

Put the card in the Pi, connect it to the home router by Ethernet, then power it on. The first boot takes a couple of minutes.

From the Mac:

```
ssh <user>@<host>.local
```

Then bring the Pi up to date and reboot:

```
sudo apt update && sudo apt full-upgrade -y && sudo reboot
```

## 3. Install the lab

Copy the script from the Mac:

```
scp ~/dev/natlab/pi/natlab <user>@<host>.local:
```

Install it, giving your two-letter Wi-Fi country code:

```
ssh -t <user>@<host>.local sudo ./natlab install --country NZ
```

Install does these things:
- Adds the packages it needs (hostapd, dnsmasq-base, unbound, radvd, nftables, ndppd, tayga, qrencode).
- Starts the access point in the `dual` preset.
- Prints the status and a QR code for the Wi-Fi network. Scan the code with the phone's camera to join.
- Generates a random Wi-Fi passphrase. `sudo natlab wifi` shows it and the QR code again.

Options:
- `--ssid <name>` changes the network name.
- `--channel <1-13>` changes the 2.4 GHz channel.

It starts again at boot.

## 4. Set the network

Log in (`ssh <user>@<host>.local`) and pick a preset:

| Preset | IPv4 | IPv6 | NAT64 |
|---|---|---|---|
| `dual` | home (behind NAT) | open | off |
| `v4only` | home | none | off |
| `v6only` | none | open | off |
| `nat64` | none | open | on (with DNS64) |
| `symmetric` | symmetric NAT | none | off |

Pick one with `sudo natlab preset nat64`. You can also set each part on its own, for example to keep IPv6 and block IPv4 mid-session:

```
sudo natlab mode --ipv4 blocked
```

The modes are:

- `--ipv4`
  - `home`: the Pi's NAT, then the home NAT. Port-restricted cone, or stricter if the home NAT is.
  - `symmetric`: a new external port for every destination.
  - `blocked`: the device keeps its address, but nothing is routed.
  - `none`: no DHCP. A device that already has a lease keeps it for up to 10 minutes; rejoin the network to drop it at once.
- `--ipv6`
  - `open`: native addresses from the home /64, with inbound allowed by the lab. The home router's IPv6 firewall still applies: if it blocks unsolicited inbound, the app reports IPv6 as direct out only, not open.
  - `firewalled`: native addresses, with only flows the device started allowed in.
  - `blocked`: the device keeps its address, but nothing is routed.
  - `none`: router advertisements stop, and the addresses are withdrawn.
- `--nat64`
  - `on`: NAT64 on `64:ff9b::/96`, with DNS64. PREF64 is advertised too, if the Pi's radvd supports it.
  - `off`: no NAT64.

Changes apply at once, without the device leaving the network. To force a real network change on the device, switch it between `natlab` and the home Wi-Fi.

To add latency or loss towards the device:

```
sudo natlab impair --delay 200 --loss 2
```

`sudo natlab impair off` removes it.

To see the mode, what the app should report, the services and the connected devices:

```
natlab status
```

The lab gets native IPv6 by acting as an NDP (Neighbor Discovery Protocol) proxy for the home network's /64. If the Pi has no global IPv6 address, it falls back to NAT66 (IPv6 behind a NAT), and `status` says so. If the home prefix changes, run `sudo natlab apply`.

## 5. Update or remove

To update, copy the new script and run install again. Your settings, passphrase and mode are kept:

```
scp ~/dev/natlab/pi/natlab <user>@<host>.local: && ssh -t <user>@<host>.local sudo ./natlab install
```

To remove the lab, leaving its packages installed:

```
ssh -t <user>@<host>.local sudo natlab clean
```

To remove the lab and the packages install added:

```
ssh -t <user>@<host>.local sudo natlab clean --purge
```

Clean does these things:
- Stops and deletes natlab's services, its firewall table, its configuration (`/etc/natlab`) and the script itself.
- Restores the IP forwarding settings it found.
- Hands the Wi-Fi back to NetworkManager.

## Troubleshooting

- The access point doesn't appear: `journalctl -u natlab-hostapd -b`
- No addresses: `journalctl -u natlab-dhcp -u natlab-radvd -b`
- No DNS: `journalctl -u natlab-dns -b`
- NAT64: `journalctl -u natlab-tayga -b`
- Native IPv6: `journalctl -u natlab-ndppd -b`
- Re-run the whole setup for the current mode: `sudo natlab apply`

## Limits

- **Impairment** applies only to traffic towards the device.
- **Wi-Fi** is 2.4 GHz only.
- **More open modes:** full cone, restricted cone and open IPv4 can't come from behind the home NAT. They need the AWS slots (phase 2).
