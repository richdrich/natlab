# natlab

A network lab for testing on different IP and NAT configurations. A test device (iPhone, Mac, Android phone) joins the lab's Wi-Fi network, and a configurator page or REST API picks the network it gets: IPv4 only, IPv6 only with NAT64, full cone, restricted cone, port-restricted cone or symmetric NAT, firewalled IPv6, or mid-session loss of one IP family.

## Why Wi-Fi, not a VPN

A VPN (virtual private network) on the phone sits on top of the phone's real network. Changing the lab's mode then raises no network-change event on the phone, and iOS doesn't run CLAT (its own IPv4-to-IPv6 translation, 464XLAT) through a VPN. A Wi-Fi network from the lab gives the phone a real network: real router advertisements, DHCP (Dynamic Host Configuration Protocol), network-change events and CLAT.

## Design

### Tier 1: Raspberry Pi 4 router

Built: `pi/natlab`, one script; [pi/README.md](pi/README.md) has setup, modes, the selftest and diagnosis.

```
home router ──eth0── Pi 4 ──br-natlab──┬── wlan0 (access point) ── test device
 (native IPv6,         nftables, Tayga, └── natlab-t0 ── selftest client (namespace)
  NATed IPv4)          Unbound, radvd, dnsmasq, tc, NDP proxy
```

- **Uplink:** the Pi's Ethernet port to the home router.
- **Lab side:** a bridge, `br-natlab`, holding the built-in Wi-Fi as an access point (hostapd) and, during `selftest`, a virtual client.
- **Addressing and names:**
  - dnsmasq gives out IPv4 addresses.
  - radvd sends IPv6 router advertisements, with PREF64 (which advertises the NAT64 prefix).
  - Unbound resolves names, with DNS64 (synthesised IPv6 addresses for IPv4-only names) when NAT64 is on.
- **Behaviour:** nftables, Tayga and `tc netem`, all driven from one mode description.

Modes the Pi provides alone:

| Mode | How |
|---|---|
| IPv6 only + NAT64/DNS64 | Tayga on `64:ff9b::/96`, home IPv4 outside; no IPv4 on the SSID |
| IPv4 symmetric | `masquerade fully-random` over the home NAT |
| IPv4 home | the Pi's NAT, then the home NAT's own behaviour |
| IPv6 open | native addresses from the home /64, through natlab's own NDP (Neighbor Discovery Protocol) proxy and a policy-routing table |
| IPv6 firewalled | stateful nftables: inbound only for flows the client started |
| Family blocked or none | drop one family mid-session (the device keeps its address), or stop handing it out |
| Impairment | `tc netem` latency and loss |

A genuine network change is the phone switching between the lab SSID and the home Wi-Fi.

`sudo natlab selftest` checks every mode with a virtual client, without a phone.

### Tier 2: the AWS entry node

Built: `aws/`. [aws/README.md](aws/README.md) has setup, how it works and its limits.

A Pi behind the home NAT can't be more open than that NAT. For more open modes, the Pi sends the lab's traffic over WireGuard to an entry node, an EC2 instance, and lab devices appear on the internet there:

```
lab device ── Pi ══ WireGuard ══ entry node (EC2) ── internet
                                  IPv4: behind the slot Elastic IP, with the chosen NAT type
                                  IPv6: lab /64 address mapped 1:1 into the instance's delegated /80
```

| Preset | IPv4 | IPv6 |
|---|---|---|
| `aws-open` | full cone: anyone may send to a mapped port | open: unsolicited inbound reaches the device |
| `aws-restricted` | restricted cone: only from addresses the device has sent to | firewalled |
| `aws-portrestricted` | port-restricted cone: only from address and port pairs the device has sent to | firewalled |
| `aws-symmetric` | symmetric: a new port per destination | firewalled |

The stack is created and deleted on demand (`aws/natlab_aws.sh up` and `down`). It's for test traffic only, has no inbound SSH (it uses SSM Session Manager), and the Pi reaches its agent only through the tunnel.

### Configurator

A small web app on the Pi, reachable from the LAN only:

- Set the mode: an IPv4 mode × an IPv6 mode, plus impairment. It applies at once, without the phone reconnecting.
- Show the expected outcome: the public addresses, and the NAT type that STUN (Session Traversal Utilities for NAT) should report.
- When a mode needs AWS, bring up the tunnel and configure the slot.
- Every mode can also be set with a single-line `curl` command.

## Hardware

- Raspberry Pi 4 with Raspberry Pi OS Lite (64-bit).
- Optional: a TP-Link TL-WR802N in Access Point mode as a second SSID with its own mode. This needs a second Ethernet port on the Pi (a USB Ethernet adapter).

## Plan

1. Pi: a setup script, the mode engine and a selftest. **Done** (`pi/natlab`). The configurator page is still to do; until then, modes are set over SSH.
2. AWS: a CloudFormation stack and script (`up`, `down`, `status`), the NAT types, and the Pi-to-entry tunnel. **Done** (`aws/`). On a Starlink uplink this is also the only way to get open inbound IPv6, because the Starlink router blocks it.
3. A matrix runner that runs a client under test in every mode. `natlab client` makes this possible on the Pi, for any preset, including the aws-* ones.
4. One page per mode saying what the app should report.
