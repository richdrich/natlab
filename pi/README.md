# Raspberry Pi lab router

`pi/natlab` turns a Raspberry Pi 4 into a Wi-Fi test router whose IP configuration is a setting. The Pi's Ethernet port is the uplink to the home router, and its built-in Wi-Fi is the test network (SSID `natlab`). It is one script: copy it to the Pi, install, set modes, test the lab with `selftest`, and clean it off again.

```
home router ──eth0── Pi 4 ──br-natlab──┬── wlan0 (access point) ── phone
                                        └── natlab-t0 ── selftest client (network namespace)
```

The Wi-Fi is a port of a bridge, `br-natlab`. Every lab service and rule works on the bridge, so the selftest's virtual client gets exactly what a phone gets.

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
- Adds the packages it needs (hostapd, dnsmasq-base, unbound, radvd, nftables, tayga, qrencode, tcpdump, udhcpc).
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

With an AWS entry node attached, four more presets put devices on the internet at the entry node, with a public IPv4 address behind a chosen NAT type and a public IPv6 address no home router filters: `aws-open`, `aws-restricted`, `aws-portrestricted` and `aws-symmetric`. See [../aws/README.md](../aws/README.md).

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

### How native IPv6 works

Lab devices take addresses from the home network's /64, so the home router looks for them on the Pi's Ethernet side. Three pieces make that work:

- **The NDP proxy:** a small daemon (`natlab-ndp`) watches the lab bridge for addresses in the /64 and adds a kernel proxy entry on `eth0` for each one. The kernel then answers the router's NDP (Neighbor Discovery Protocol) lookups for that address at once. Entries not seen for 15 minutes expire.
- **The routing rules:** traffic the Pi forwards to the /64 (from `eth0`, from NAT64, or from another lab device) is looked up in routing table 77, which sends it into the lab. The Pi's own traffic uses the normal routes, so the Pi still reaches home hosts over IPv6. Routing the whole /64 into the lab would cut off SSH over IPv6.
- **The lab ULA:** devices also get an address from the lab's ULA (unique local address) prefix `fd77:6e61:746c::/64`, where the lab's DNS server lives.

If the Pi has no global IPv6 address, the lab falls back to NAT66 (IPv6 behind a NAT), and `status` says so. If the home prefix changes, run `sudo natlab apply`.

Debian's ndppd (0.2.4) was tried first and dropped. It loses the first answer from a new device, leaving a new address unreachable for 30 s or more, and its `autowire` setting adds no routes.

## 5. Test the lab

`selftest` checks the lab without a phone. It adds a virtual client to the lab bridge in a network namespace (`natlab-test`), puts the lab through each preset, and has the client join afresh each time. It checks DHCP, routing, DNS, DNS64, NAT64 and NAT behaviour (with STUN, Session Traversal Utilities for NAT), then puts back the mode the lab was in. It takes about 3 minutes, and Wi-Fi devices on the lab see the same mode changes while it runs.

```
ssh -t <user>@<host>.local sudo natlab selftest
```

Add `--verbose` to see the client's addresses and routes after each join, and the output of any failing check. It exits non-zero if any check fails.

| Step | Checks |
|---|---|
| `dual` | DHCPv4 lease; IPv4 and IPv6 reach the internet; DNS over both; IPv4 STUN mapping independent of destination; IPv6 STUN mapped address is the client's own |
| `v4only` | IPv4 works; no address from the lab prefix; no IPv6 route out |
| `v6only` | no DHCPv4 lease; no IPv4; IPv6 works; NAT64 prefix not routed |
| `nat64` | no DHCPv4 lease; IPv6 works; DNS64 synthesises `ipv4only.arpa`; `64:ff9b::1.1.1.1` answers through NAT64; PREF64 configured |
| `symmetric` | IPv4 works; STUN shows a new mapping per destination |
| IPv4 blocked mid-session | client keeps its IPv4 address; IPv4 fails; IPv6 still works |
| IPv6 blocked mid-session | client keeps its IPv6 address; IPv6 fails; IPv4 still works |
| impairment | the gateway answers in under 100 ms, then takes 300 ms or more with `--delay 300` |

It also reports how long the client waits for its first IPv6 reply after joining, which shows how quickly the NDP proxy works.

The selftest doesn't cover inbound traffic to the client (open versus firewalled IPv6), which needs a peer outside the home network, or anything a phone does differently from a Linux client.

### Results on a Starlink connection

On Starlink, IPv4 is behind carrier-grade NAT (CGNAT), and IPv6 is native but the Starlink router blocks unsolicited inbound IPv6. In the `dual` preset, an app's NAT classification on an iPhone was the same as on the home Wi-Fi: IPv4 restricted cone, and IPv6 outbound only (no unsolicited inbound). So the lab's `--ipv6 open` can't be more open than that on Starlink.

### Run your own program in the lab

`natlab client` keeps the selftest's virtual client up, so a program under test can run in the lab while you change the network under it with `natlab mode` or `natlab preset`. This is the way to test a networking program's behaviour in each configuration automatically, without a phone.

| Command | What it does |
|---|---|
| `sudo natlab client up` | Creates the client, if it isn't there yet, and joins it to the lab. Prints its addresses and routes. |
| `sudo natlab client rejoin` | Leaves and joins again: drops the addresses, then retries DHCP and waits for router advertisements. Run it after `preset` for a fresh join. |
| `sudo natlab client exec [--user <name>] -- <command>` | Runs a command in the lab, as root or as `<name>`. Its exit status is the command's. |
| `sudo natlab client status` | Prints the client's addresses and routes. |
| `sudo natlab client down` | Removes the client. |

For example, to see what a program reports when IPv4 drops out from under it:

```
sudo natlab preset dual && sudo natlab client up && (sudo natlab client exec --user "$USER" -- ./myprogram > run.log 2>&1 &) && sleep 60 && sudo natlab mode --ipv4 blocked && sleep 60 && sudo natlab mode --ipv4 home
```

To make the client's link go down, as when a device leaves every network, run `sudo natlab client exec -- ip link set dev natlab-t1 down`. `client rejoin` brings it back.

`selftest` uses the same client and removes it when it finishes, so don't run the two at once.

## 6. Diagnose

- **`sudo natlab diag`:** one read-only report covering forwarding settings, the bridge, the firewall table with packet counters, routes, the IPv6 rules and table 77, neighbours, NDP proxy entries, DHCP leases and recent service logs.
- **`sudo natlab capture`:** prints packets for 20 s. The default filter shows IPv6 neighbour discovery and router advertisements, plus IPv6 traffic for the lab's prefix.
  - `--seconds <n>` sets the duration.
  - `--if lan|lab|wlan|nat64|both` picks the interfaces. The default `both` is `eth0` and the bridge.
  - Anything after the options is a tcpdump filter, for example `sudo natlab capture --if lab "udp and not port 53"`.

## 7. Update or remove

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
- Stops and deletes natlab's services, the bridge, the selftest namespace, its firewall table, routing table 77 and its rules, the NDP proxy entries, its configuration (`/etc/natlab`) and the script itself.
- Restores the IP forwarding settings it found.
- Hands the Wi-Fi back to NetworkManager.

## Troubleshooting

Start with `sudo natlab selftest --verbose` and `sudo natlab diag`. Then:

- The access point doesn't appear: `journalctl -u natlab-hostapd -b`
- No addresses: `journalctl -u natlab-dhcp -u natlab-radvd -b`
- No DNS: `journalctl -u natlab-dns -b`
- NAT64: `journalctl -u natlab-tayga -b`, and `sudo natlab capture --if nat64 "icmp or icmp6"`
- Native IPv6: `journalctl -u natlab-ndp -b` lists each address the proxy has added. Use `sudo natlab capture` to watch the router's lookups and the answers.
- To re-run the whole setup for the current mode: `sudo natlab apply`

Lessons from the first hardware run:
- `/run` is mounted `noexec`, so scripts that must be executed live in `/var/lib/natlab`.
- udhcpc runs its hook with a minimal PATH, so the hook names `ip` by its full path.

## Limits

- **Impairment** applies only to traffic towards the device.
- **The Pi itself** can't reach a lab device's address in the home /64. Its own traffic uses the normal routes, which send it out of `eth0`. Devices reach the Pi on the lab addresses (`192.168.77.1` and `fd77:6e61:746c::1`).
- **Wi-Fi** is 2.4 GHz only.
- **More open modes:** full cone, restricted cone and open IPv4 can't come from behind the home NAT. They need the AWS slots (phase 2).
