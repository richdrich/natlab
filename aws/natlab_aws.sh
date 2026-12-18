#!/usr/bin/env bash
# aws/natlab_aws.sh
#
# Purpose: create, check and delete natlab's AWS entry node (aws/natlab_aws.yaml), and attach the
# natlab Pi to it. With it attached, the Pi's aws-* presets give lab devices a public IPv4 address
# behind a chosen NAT type (full cone, restricted, port-restricted or symmetric) and a public IPv6
# /64 that no home router filters. Run it on a computer with AWS credentials and ssh access to the
# Pi (key login, with passwordless sudo for /usr/local/sbin/natlab).
#
# Usage:
#   aws/natlab_aws.sh up --host <user@pi> [--region <region>] [--stack <name>]
#   aws/natlab_aws.sh status --host <user@pi> [--region <region>] [--stack <name>]
#   aws/natlab_aws.sh down --host <user@pi> [--region <region>] [--stack <name>]
#
# up creates or updates the stack, installs aws/natlab-entry on the instance through SSM Run Command,
# gives it the Pi's WireGuard and SSH public keys, and attaches the Pi (natlab aws attach). down
# detaches the Pi and deletes the stack, including both Elastic IPs. The defaults are us-east-2
# (Ohio, about 10 ms from us-east-1) and stack natlab-entry. The instance and its two Elastic IPs cost about $0.03 an hour while up.

set -euo pipefail

SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
REGION=us-east-2
STACK=natlab-entry
HOST=""

die() { echo "natlab_aws: $*" >&2; exit 1; }
usage() { sed -n '/^# Usage:/,/^# up creates/p' "${BASH_SOURCE[0]}" | sed '$d; s/^# \{0,1\}//'; exit "${1:-0}"; }

[[ $# -ge 1 ]] || usage 1
CMD=$1
shift
while [[ $# -gt 0 ]]; do
  case $1 in
    --host) HOST=${2:-}; shift 2 ;;
    --region) REGION=${2:-}; shift 2 ;;
    --stack) STACK=${2:-}; shift 2 ;;
    -h | --help) usage 0 ;;
    *) usage 1 ;;
  esac
done
[[ -n $HOST ]] || die "--host <user@pi> is required"

awsr() { aws --region "$REGION" "$@"; }
pi() { ssh -o BatchMode=yes "$HOST" "$@"; }

output() {
  awsr cloudformation describe-stacks --stack-name "$STACK" --query "Stacks[0].Outputs[?OutputKey=='$1'].OutputValue" --output text
}

# Runs a shell script on the instance through SSM Run Command and prints its output; fails if it does.
run_on_entry() {
  local id=$1 script=$2 params cmd_id status
  params=$(python3 -I -c 'import json, sys; print(json.dumps({"commands": [sys.argv[1]], "executionTimeout": ["600"]}))' "$script")
  cmd_id=$(awsr ssm send-command --instance-ids "$id" --document-name AWS-RunShellScript --comment "natlab entry node" --parameters "$params" --query Command.CommandId --output text)
  for _ in $(seq 1 120); do
    status=$(awsr ssm get-command-invocation --command-id "$cmd_id" --instance-id "$id" --query Status --output text 2>/dev/null || echo Pending)
    case $status in
      Success) awsr ssm get-command-invocation --command-id "$cmd_id" --instance-id "$id" --query StandardOutputContent --output text; return 0 ;;
      Failed | Cancelled | TimedOut)
        awsr ssm get-command-invocation --command-id "$cmd_id" --instance-id "$id" --query '[StandardOutputContent,StandardErrorContent]' --output text >&2
        return 1
        ;;
    esac
    sleep 3
  done
  die "the command on the instance didn't finish"
}

wait_for_ssm() {
  local id=$1 ping
  echo "==> waiting for the instance to register with Session Manager"
  for _ in $(seq 1 60); do
    ping=$(awsr ssm describe-instance-information --filters "Key=InstanceIds,Values=$id" --query 'InstanceInformationList[0].PingStatus' --output text 2>/dev/null || true)
    [[ $ping == Online ]] && return 0
    sleep 5
  done
  die "the instance never came online in Session Manager"
}

cmd_up() {
  pi 'sudo -n /usr/local/sbin/natlab help 2>/dev/null | grep -q "natlab aws"' || die "$HOST has no natlab with the aws command, or no passwordless sudo for it: copy the current pi/natlab and run install"

  echo "==> deploying stack $STACK in $REGION"
  awsr cloudformation deploy --stack-name "$STACK" --template-file "$SCRIPT_DIR/natlab_aws.yaml" --capabilities CAPABILITY_IAM --no-fail-on-empty-changeset >/dev/null
  local id entry slot slot_private prefix port
  id=$(output InstanceId)
  entry=$(output EntryPublicIp)
  slot=$(output SlotPublicIp)
  slot_private=$(output SlotPrivateIp)
  # CloudFormation's Fn::Cidr writes the prefix uncompressed (…:0:0:0:0/64); use the usual form.
  prefix=$(python3 -I -c 'import ipaddress, sys; print(ipaddress.ip_network(sys.argv[1]))' "$(output LabIpv6Prefix)")
  port=$(output WireGuardPort)
  local delegated eni
  eni=$(output EntryInterfaceId)
  # The template can't ask for the /80 (EC2 refuses an interface created with both an address
  # count and a prefix count), so delegate it here, once; a stack that already has it keeps it.
  delegated=$(awsr ec2 describe-network-interfaces --network-interface-ids "$eni" --query 'NetworkInterfaces[0].Ipv6Prefixes[0].Ipv6Prefix' --output text)
  if [[ $delegated != */80 ]]; then
    echo "==> delegating an IPv6 /80 to the entry interface"
    awsr ec2 assign-ipv6-addresses --network-interface-id "$eni" --ipv6-prefix-count 1 >/dev/null
    for _ in $(seq 1 30); do
      delegated=$(awsr ec2 describe-network-interfaces --network-interface-ids "$eni" --query 'NetworkInterfaces[0].Ipv6Prefixes[0].Ipv6Prefix' --output text)
      [[ $delegated == */80 ]] && break
      sleep 2
    done
  fi
  [[ $delegated == */80 ]] || die "the interface has no delegated IPv6 /80: $delegated"
  echo "    instance $id, entry $entry, slot $slot ($slot_private), lab /64 $prefix, public IPv6 /80 $delegated"

  wait_for_ssm "$id"
  echo "==> waiting for the instance's packages"
  for _ in $(seq 1 60); do
    run_on_entry "$id" 'test -f /var/lib/natlab-entry-ready' >/dev/null 2>&1 && break
    sleep 5
  done

  echo "==> installing natlab-entry"
  local payload entry_key
  payload=$(gzip -9c "$SCRIPT_DIR/natlab-entry" | base64 | tr -d '\n')
  local setup_out
  setup_out=$(run_on_entry "$id" "echo $payload | base64 -d | gunzip > /tmp/natlab-entry && bash /tmp/natlab-entry setup --slot-ip $slot_private --lab-v6 $prefix --delegated $delegated")
  entry_key=$(grep -E '^[A-Za-z0-9+/]{42,43}=$' <<<"$setup_out" | tail -n 1 || true)
  [[ -n $entry_key ]] || die "natlab-entry setup didn't print a WireGuard key: $setup_out"

  echo "==> exchanging keys with the Pi"
  local keys pi_wg pi_ssh
  keys=$(pi 'sudo -n /usr/local/sbin/natlab aws keys')
  pi_wg=$(sed -n 's/^WG //p' <<<"$keys")
  pi_ssh=$(sed -n 's/^SSH //p' <<<"$keys")
  [[ -n $pi_wg && -n $pi_ssh ]] || die "the Pi didn't print its keys"
  run_on_entry "$id" "/usr/local/sbin/natlab-entry peer --wg-key '$pi_wg' --ssh-key '$pi_ssh'" >/dev/null

  echo "==> attaching the Pi"
  pi "sudo -n /usr/local/sbin/natlab aws attach --endpoint $entry:$port --peer '$entry_key' --v6-prefix $prefix --v6-public $delegated --slot-ip $slot"
  echo "==> up: on the Pi, sudo natlab preset aws-open (or aws-restricted, aws-portrestricted, aws-symmetric)"
}

cmd_status() {
  local state
  state=$(awsr cloudformation describe-stacks --stack-name "$STACK" --query 'Stacks[0].StackStatus' --output text 2>/dev/null) || die "no stack $STACK in $REGION"
  echo "stack $STACK: $state, entry $(output EntryPublicIp), slot $(output SlotPublicIp), lab /64 $(output LabIpv6Prefix)"
  pi 'sudo -n /usr/local/sbin/natlab aws status' || true
}

cmd_down() {
  echo "==> detaching the Pi"
  pi 'sudo -n /usr/local/sbin/natlab aws detach' || echo "    (the Pi wasn't attached, or isn't reachable)"
  echo "==> deleting stack $STACK in $REGION"
  awsr cloudformation delete-stack --stack-name "$STACK"
  awsr cloudformation wait stack-delete-complete --stack-name "$STACK"
  echo "==> down"
}

case $CMD in
  up) cmd_up ;;
  status) cmd_status ;;
  down) cmd_down ;;
  *) usage 1 ;;
esac
