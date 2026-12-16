#!/usr/bin/env bash
set -Eeuo pipefail

[[ $EUID -eq 0 ]] || { echo "Run as root: sudo bash tests/integration.sh" >&2; exit 1; }
for command in ip nft python3 timeout; do
  command -v "$command" >/dev/null 2>&1 || { echo "Missing dependency: $command" >&2; exit 1; }
done

ROOT=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
TMP=$(mktemp -d)
SERVER=fwpro-srv
CLIENT=fwpro-cli
PID4=""
PID6=""
cleanup() {
  [[ -z $PID4 ]] || kill "$PID4" 2>/dev/null || true
  [[ -z $PID6 ]] || kill "$PID6" 2>/dev/null || true
  for namespace in "$SERVER" "$CLIENT"; do
    ip netns pids "$namespace" 2>/dev/null | xargs -r kill 2>/dev/null || true
    ip netns del "$namespace" 2>/dev/null || true
  done
  rm -rf -- "$TMP"
}
trap cleanup EXIT

export FW_CONFIG="$TMP/firewall.conf"
export FW_BLOCKLIST="$TMP/blocked.list"
export FW_STATE_DIR="$TMP/state"
export FW_RUN_DIR="$TMP/run"

source "$ROOT/lib/common.sh"
source "$ROOT/lib/config.sh"
source "$ROOT/lib/policy.sh"
source "$ROOT/lib/network.sh"
source "$ROOT/lib/protection.sh"
source "$ROOT/lib/ruleset.sh"

config_defaults
SSH_PORT="nao"
TCP_PORTS="18080,18081"
TRAP_PORTS=""
TRUSTED=""
config_save
: > "$FW_BLOCKLIST"

cat > "$TMP/server4.py" <<'PY'
import socket
sock = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
sock.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
sock.bind(("0.0.0.0", 18080))
sock.listen()
while True:
    client, _ = sock.accept()
    client.close()
PY
cat > "$TMP/server6.py" <<'PY'
import socket
sock = socket.socket(socket.AF_INET6, socket.SOCK_STREAM)
sock.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
sock.bind(("::", 18081))
sock.listen()
while True:
    client, _ = sock.accept()
    client.close()
PY

ip netns add "$SERVER"
ip netns add "$CLIENT"
ip link add fwpro0 type veth peer name fwpro1
ip link set fwpro0 netns "$SERVER"
ip link set fwpro1 netns "$CLIENT"
ip -n "$SERVER" link set lo up
ip -n "$CLIENT" link set lo up
ip -n "$SERVER" addr add 10.77.0.1/24 dev fwpro0
ip -n "$CLIENT" addr add 10.77.0.2/24 dev fwpro1
ip -n "$SERVER" -6 addr add fd00:77::1/64 dev fwpro0 nodad
ip -n "$CLIENT" -6 addr add fd00:77::2/64 dev fwpro1 nodad
ip -n "$SERVER" link set fwpro0 up
ip -n "$CLIENT" link set fwpro1 up

ip netns exec "$SERVER" python3 "$TMP/server4.py" >"$TMP/http4.log" 2>&1 &
PID4=$!
ip netns exec "$SERVER" python3 "$TMP/server6.py" >"$TMP/http6.log" 2>&1 &
PID6=$!
sleep 2
kill -0 "$PID4" 2>/dev/null || { echo "IPv4 test server failed to start" >&2; cat "$TMP/http4.log" >&2; exit 1; }
kill -0 "$PID6" 2>/dev/null || { echo "IPv6 test server failed to start" >&2; cat "$TMP/http6.log" >&2; exit 1; }

ruleset_emit > "$TMP/rules.nft"
ip netns exec "$SERVER" nft -c -f "$TMP/rules.nft"
ip netns exec "$SERVER" nft -f "$TMP/rules.nft"

connect4() {
  ip netns exec "$CLIENT" python3 -c 'import socket; s=socket.create_connection(("10.77.0.1", 18080), 2); s.close()' >/dev/null 2>&1
}
connect6() {
  ip netns exec "$CLIENT" python3 -c 'import socket; s=socket.create_connection(("fd00:77::1", 18081), 2); s.close()' >/dev/null 2>&1
}
connect_closed() {
  ip netns exec "$CLIENT" python3 -c 'import socket; s=socket.create_connection(("10.77.0.1", 18082), 2); s.close()' >/dev/null 2>&1
}

connect4 || { echo "FAIL: IPv4 allowed port did not respond" >&2; exit 1; }
echo "PASS: IPv4 allowed port"
if ! connect6; then
  echo "FAIL: IPv6 allowed port did not respond" >&2
  ip -n "$SERVER" -6 addr show dev fwpro0 >&2 || true
  ip -n "$CLIENT" -6 addr show dev fwpro1 >&2 || true
  ip -n "$CLIENT" -6 route show >&2 || true
  ip netns exec "$SERVER" nft list table inet "$FW_TABLE" >&2 || true
  cat "$TMP/http6.log" >&2 || true
  exit 1
fi
echo "PASS: IPv6 allowed port"
if connect_closed; then
  echo "FAIL: closed port was reachable" >&2
  exit 1
fi
echo "PASS: default-deny policy"

# Validate SSH meters and temporary trap bans against the target nftables parser.
SSH_PORT="22"
SSH_SOURCES="192.0.2.44,2001:db8::44"
TCP_PORTS="22,18080,18081"
TRAP_PORTS="2323"
BAN_DURATION="10m"
{
  printf 'delete table inet %s\n' "$FW_TABLE"
  ruleset_emit
} > "$TMP/rules-security.nft"
ip netns exec "$SERVER" nft -c -f "$TMP/rules-security.nft"
grep -q 'meter ssh_meter4' "$TMP/rules-security.nft"
grep -q 'meter ssh_meter6' "$TMP/rules-security.nft"
grep -q 'add @banned4' "$TMP/rules-security.nft"
grep -q 'add @banned6' "$TMP/rules-security.nft"
echo "PASS: SSH rate meters and trap-port ban rules parse"

# Validate NAT and both address families without changing the running test policy.
ROUTER="sim"
ROUTER_IPV6="sim"
WAN_INTERFACE="fwpro0"
LAN_INTERFACE="fwpro1"
PORT_FORWARD="8080:10.77.0.2:18080/tcp 8081:[fd00:77::2]:18081/tcp"
{
  printf 'delete table inet %s\n' "$FW_TABLE"
  ruleset_emit
} > "$TMP/rules-router.nft"
ip netns exec "$SERVER" nft -c -f "$TMP/rules-router.nft"
grep -Fq 'dnat ip to 10.77.0.2:18080' "$TMP/rules-router.nft"
grep -Fq 'dnat ip6 to [fd00:77::2]:18081' "$TMP/rules-router.nft"
echo "PASS: IPv4/IPv6 NAT and port forwarding rules parse"

ROUTER="nao"
ROUTER_IPV6="nao"
WAN_INTERFACE="eth0"
LAN_INTERFACE="eth1"
PORT_FORWARD=""
SSH_PORT="nao"
TRAP_PORTS=""

# A blocked source must remain blocked even when it is also trusted.
printf '10.77.0.2\n' > "$FW_BLOCKLIST"
TRUSTED="10.77.0.2"
{
  printf 'delete table inet %s\n' "$FW_TABLE"
  ruleset_emit
} > "$TMP/rules-blocked.nft"
ip netns exec "$SERVER" nft -c -f "$TMP/rules-blocked.nft"
ip netns exec "$SERVER" nft -f "$TMP/rules-blocked.nft"
if connect4; then
  echo "FAIL: blocked source bypassed the deny list" >&2
  exit 1
fi
echo "PASS: deny list takes precedence over trusted allow list"

ip netns exec "$SERVER" nft delete table inet "$FW_TABLE"
echo "All namespace integration tests passed."
