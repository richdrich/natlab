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

`sudo natlab selftest` checks every mode with a virtual client (32 checks), without a phone.

### Tier 2: AWS slots

A Pi behind the home NAT can't be more open than that NAT. For more open modes, the Pi routes the test SSID over WireGuard to a slot on a dual-stack EC2 instance. Each slot has its own Elastic IP and network namespace:

| Mode | How |
|---|---|
| Full cone | static 1:1 SNAT and DNAT, all inbound allowed |
| Restricted cone | 1:1 mapping; inbound only from addresses the slot has sent to (nftables dynamic set with a timeout) |
| Port-restricted cone | as restricted, keyed on address and port |
| Symmetric, UDP blocked, short binding timeout | as on the Pi |
| IPv6 open or firewalled | addresses from an AWS /80 prefix delegation |

The stack is created and deleted on demand. It is for test traffic only, has no SSH (it uses SSM Session Manager), and its management API is reachable only through the tunnel. A later phase runs a client under test inside the slots, for an automated matrix of modes.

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
2. AWS: a CloudFormation stack and script (`up`, `down`, `status`), the slot modes, and the Pi-to-slot tunnel. On a Starlink uplink this is also the only way to get open inbound IPv6, because the Starlink router blocks it.
3. A matrix runner on the slots, which runs a client under test in every mode.
4. One page per mode saying what the app should report.
