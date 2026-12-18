# The AWS entry node

A Pi behind a home NAT can't give lab devices anything more open than that NAT. The entry node is an EC2 instance at the far end of a WireGuard tunnel from the Pi. With the Pi attached to it, the `aws-*` presets put lab devices on the internet at the entry node, with a public IPv4 address behind a NAT type you choose and a public IPv6 address that no home router filters.

```
lab device ── Pi ══ WireGuard ══ entry node (EC2) ── internet
                                  IPv4: behind the slot Elastic IP, with the chosen NAT type
                                  IPv6: lab /64 address mapped 1:1 into the instance's delegated /80
```

| Preset | IPv4 | IPv6 |
|---|---|---|
| `aws-open` | full cone: anyone may send to a mapped port | open: unsolicited inbound reaches the device |
| `aws-restricted` | restricted cone: only from addresses the device has sent to | firewalled: only replies |
| `aws-portrestricted` | port-restricted cone: only from address and port pairs the device has sent to | firewalled |
| `aws-symmetric` | symmetric: a new port per destination | firewalled |

The parts can also be set on their own, for example `sudo natlab mode --uplink aws --ipv4 restricted --ipv6 open`. `blocked` and `none` work with the AWS uplink as they do at home. NAT64 isn't offered with it.

## What you need

- A natlab Pi, installed and running (see [../pi/README.md](../pi/README.md)), reachable from your computer by ssh with key login, and with passwordless sudo for `/usr/local/sbin/natlab`.
- On your computer: the AWS CLI (command-line interface), with credentials for the account to use, and `python3`.
- Room in the region for one more VPC (virtual private cloud) and internet gateway. The default limit is 5 of each.

## Bring it up, use it, take it down

Create the stack, install the agent and attach the Pi. It takes about 5 minutes the first time:

```
aws/natlab_aws.sh up --host <user>@<host>.local
```

Then, on the Pi:

```
sudo natlab preset aws-open
```

`natlab status` shows the entry node, the slot address, and what each mode should give. To check the stack and the tunnel from your computer:

```
aws/natlab_aws.sh status --host <user>@<host>.local
```

To detach the Pi (it goes back to the home uplink) and delete everything the stack created, including both Elastic IPs:

```
aws/natlab_aws.sh down --host <user>@<host>.local
```

While it's up, the instance and its two Elastic IPs cost about $0.03 an hour. The default region is us-east-2. Use `--region` and `--stack` to change it, the same on every command.

## How it works

- **The stack (`natlab_aws.yaml`):**
  - a VPC with an Amazon IPv6 /56, split into two /64s;
  - one t4g.small Ubuntu instance in the first /64, on a network interface with source/destination checking off, a second private IPv4 address and a delegated IPv6 /80 (which `up` assigns once the stack exists, because EC2 refuses an interface created with both an IPv6 address and an IPv6 prefix);
  - two Elastic IPs: one for the instance (and the WireGuard endpoint), and the slot address lab devices appear behind;
  - a security group that lets traffic in, because nftables on the instance and on the Pi decides what reaches a device;
  - Session Manager access only: there is no inbound SSH.
- **The agent (`natlab-entry`):** `natlab_aws.sh` installs it with SSM Run Command. It ends the WireGuard tunnel, routes the lab's networks through it, and applies the NAT:
  - **IPv4:** lab traffic leaves through the slot address, which AWS maps 1:1 to its Elastic IP. In the cone types, a dynamic map remembers which device each public port belongs to, so the device keeps its port. The types differ only in which inbound traffic they allow. A port's entry lasts 3 minutes after the device's last packet from it, like a NAT's UDP binding. The kernel can't replace an entry from the packet path, so a device that rejoins with a new address (an iPhone rotating its private Wi-Fi address, say) may find a reused port still pointing at its old address for up to 3 minutes.
  - **IPv6:** see below.
- **The Pi's end (`natlab aws`):**
  - `keys` makes the Pi's WireGuard and SSH keys;
  - `attach` brings the tunnel up;
  - with the AWS uplink, a routing rule (table 78) sends everything the lab sends through the tunnel, and the Pi doesn't NAT it;
  - the Pi sets the entry node's NAT type over SSH inside the tunnel, as a user whose key may only run `mode`, `map6` or `status`.
- **MTU:** the tunnel's MTU is 1420. In aws mode, DHCP and the router advertisements give lab devices that MTU, and TCP's MSS (maximum segment size) is clamped to fit.

### IPv6: one-to-one prefix translation

AWS won't route a /64 to an instance from the internet. An ingress route on the internet gateway, sending the lab subnet's /64 to the instance's interface, was tried: VPC Flow Logs showed the outbound traffic accepted, but no inbound traffic ever reached the instance. AWS does deliver the addresses of a prefix delegated to the interface, but delegated prefixes are /80s, and devices need a /64 for SLAAC.

So devices take addresses from the lab subnet's /64 by SLAAC, as they would at home. The entry node maps each one to an address in its /80, one-to-one and in both directions: the /80 prefix plus the device's low 48 bits, or the next free address if another device already holds that one. The mapping table is kept on disk, so a device keeps its public address. The Pi's NDP watcher (`natlab-ndp`) reports each lab address to the entry node as soon as the device checks it for duplicates, so a device can be reached before it has sent anything.

To the outside, each device has one consistent public IPv6 address, the same for every destination and every port. That's a prefix translation (NPTv6, network prefix translation) rather than routing, so a STUN server reports the /80 address, not the device's own. Applications that classify reachability should treat an address that maps 1:1 like this as open.

## Testing

With the Pi attached, `sudo natlab selftest` also checks the aws-* presets. Because the slot address and the /80 are public, the Pi can send a packet to a lab device across the internet from its own home connection, so these checks test real inbound traffic:

| Preset | Checks |
|---|---|
| `aws-open` | DHCP; IPv4 and IPv6 through the tunnel; IPv4 STUN maps to the slot address, independent of destination; IPv6 STUN maps to the device's public address in the /80; unsolicited IPv4 and IPv6 from outside reach the device |
| `aws-restricted` | IPv4 and IPv6 through the tunnel; unsolicited IPv4 and IPv6 from outside are dropped |
| `aws-symmetric` | IPv4 through the tunnel; STUN shows a new mapping per destination |

## Troubleshooting

- **`up` fails with "The maximum number of VPCs has been reached":** the region has no room. Use another region with `--region`, or delete an unused VPC.
- **The tunnel:** `sudo natlab aws status` on the Pi shows the last handshake and the entry node's own status. `sudo natlab diag` includes the tunnel and table 78.
- **The instance:** open a shell with Session Manager, `aws ssm start-session --target <instance id> --region us-east-2`, then run `sudo natlab-entry status`. The id is in `aws cloudformation describe-stacks --stack-name natlab-entry --region us-east-2`.
