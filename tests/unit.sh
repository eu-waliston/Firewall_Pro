#!/usr/bin/env bash
set -Eeuo pipefail

ROOT=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
TMP=$(mktemp -d)
trap 'rm -rf -- "$TMP"' EXIT
export FW_CONFIG="$TMP/firewall.conf"
export FW_BLOCKLIST="$TMP/blocked.list"
export FW_STATE_DIR="$TMP/state"
export FW_RUN_DIR="$TMP/run"
export FW_ACTIVE_CONFIG="$TMP/active.conf"

source "$ROOT/lib/common.sh"
source "$ROOT/lib/config.sh"
source "$ROOT/lib/policy.sh"
source "$ROOT/lib/network.sh"
source "$ROOT/lib/protection.sh"
source "$ROOT/lib/ruleset.sh"
source "$ROOT/lib/state.sh"

pass() { printf 'PASS  %s\n' "$1"; }
fail() { printf 'FAIL  %s\n' "$1" >&2; exit 1; }

config_defaults
SSH_PORT="2222"
SSH_SOURCES="192.0.2.10,2001:db8::10"
TCP_PORTS="80,443,8080-8090"
UDP_PORTS="53,51820"
TRUSTED="10.0.0.0/8,fd00::/8"
config_save
config_load
[[ $SSH_PORT == "2222" ]] || fail "configuration round trip: SSH_PORT"
[[ $TCP_PORTS == "80,443,8080-8090" ]] || fail "configuration round trip: TCP_PORTS"
[[ $TRUSTED == "10.0.0.0/8,fd00::/8" ]] || fail "configuration round trip: TRUSTED"
pass "configuration round trip"

cat > "$TMP/legacy.conf" <<'EOF'
PORTA_SSH="2222"
SSH_ORIGENS="192.0.2.20"
PORTAS_TCP="443"
PORTAS_UDP="51820"
CONFIAVEIS="10.10.0.0/16"
ARMADILHAS="23,445"
TEMPO_BAN="30m"
ANTISPOOF="nao"
SAIDA_RESTRITA="nao"
SAIDA_TCP="53,80,443"
SAIDA_UDP="53,123"
ROTEADOR="nao"
WAN="enp1s0"
LAN="enp2s0"
ROTEADOR_IPV6="nao"
REDIRECIONAR=""
EOF
config_load "$TMP/legacy.conf"
[[ $SSH_PORT == "2222" && $TCP_PORTS == "443" && $WAN_INTERFACE == "enp1s0" ]] || fail "legacy configuration mapping"
pass "legacy configuration migration"

cat > "$TMP/unsafe.conf" <<EOF
SSH_PORT="\$(touch $TMP/injected)"
EOF
if (config_load "$TMP/unsafe.conf") >/dev/null 2>&1; then
  fail "unsafe configuration was accepted"
fi
[[ ! -e $TMP/injected ]] || fail "configuration parser executed shell content"
pass "configuration parser does not execute shell"

cat > "$TMP/unknown.conf" <<'EOF'
UNKNOWN_SETTING="yes"
EOF
if (config_load "$TMP/unknown.conf") >/dev/null 2>&1; then
  fail "unknown configuration key was accepted"
fi
pass "unknown configuration keys rejected"

config_defaults
TCP_PORTS="80,443"
TRAP_PORTS=""
TRUSTED="10.77.0.2,fd00:77::2"
SSH_PORT="22"
printf '10.77.0.2\nfd00:77::2\n' > "$FW_BLOCKLIST"
config_validate
[[ $(policy_elements ipv4_addr) == "10.77.0.2" ]] || fail "IPv4 blocklist rendering"
[[ $(policy_elements ipv6_addr) == "fd00:77::2" ]] || fail "IPv6 blocklist rendering"
pass "IPv4 and IPv6 policy sets"

if ! ruleset_emit > "$TMP/rules.nft"; then
  echo "DEBUG: ruleset_emit failed; generated output follows:" >&2
  cat "$TMP/rules.nft" >&2
  fail "ruleset generation returned non-zero"
fi
blocked_line=$(grep -n 'ip saddr @blocked4' "$TMP/rules.nft" | head -n1 | cut -d: -f1)
trusted_line=$(grep -n 'ip saddr { 10.77.0.2' "$TMP/rules.nft" | head -n1 | cut -d: -f1)
if [[ -z $blocked_line || -z $trusted_line || $blocked_line -ge $trusted_line ]]; then
  echo "DEBUG: blocked_line=$blocked_line trusted_line=$trusted_line" >&2
  grep -nE 'blocked4|trusted|saddr' "$TMP/rules.nft" >&2 || true
  fail "deny rules must precede trusted allow rules"
fi
if ! grep -q 'meter ssh_meter4' "$TMP/rules.nft"; then
  echo "DEBUG: SSH_PORT=$SSH_PORT" >&2
  grep -n 'ssh' "$TMP/rules.nft" >&2 || true
  fail "IPv4 SSH meter not generated"
fi
if ! grep -q 'meter ssh_meter6' "$TMP/rules.nft"; then
  grep -n 'ssh' "$TMP/rules.nft" >&2 || true
  fail "IPv6 SSH meter not generated"
fi
pass "ruleset ordering and per-source SSH meters"

config_defaults
SSH_PORT="2222"
SSH_SOURCES="192.0.2.10"
TCP_PORTS="2222,443"
TRAP_PORTS=""
ruleset_emit > "$TMP/ssh-restricted.nft"
ssh_allow_line=$(grep -nF 'ip saddr { 192.0.2.10 } tcp dport { 2222 } accept' "$TMP/ssh-restricted.nft" | cut -d: -f1)
ssh_deny_line=$(grep -nF 'tcp dport { 2222 } drop' "$TMP/ssh-restricted.nft" | cut -d: -f1)
tcp_open_line=$(grep -nF 'tcp dport { 2222, 443 } accept' "$TMP/ssh-restricted.nft" | cut -d: -f1)
[[ -n $ssh_allow_line && -n $ssh_deny_line && -n $tcp_open_line && $ssh_allow_line -lt $ssh_deny_line && $ssh_deny_line -lt $tcp_open_line ]] || fail "SSH source restriction must precede generic TCP allow rules"
pass "SSH source restrictions cannot be bypassed by generic TCP ports"

policy_block "192.0.2.99"
grep -Fqx "192.0.2.99" "$FW_BLOCKLIST" || fail "permanent block insertion"
policy_unblock "192.0.2.99"
if grep -Fqx "192.0.2.99" "$FW_BLOCKLIST"; then
  fail "permanent block removal"
fi
pass "permanent block management"

config_defaults
ROUTER="sim"
WAN_INTERFACE="wan0"
LAN_INTERFACE="lan0"
ROUTER_IPV6="nao"
PORT_FORWARD="8080:192.0.2.10:80/tcp"
if ! ruleset_emit > "$TMP/router-v4.nft"; then
  echo "DEBUG: IPv4 router ruleset generation failed" >&2
  cat "$TMP/router-v4.nft" >&2 || true
  fail "IPv4 router ruleset generation"
fi
grep -Fq 'meta nfproto ipv4 iifname "lan0" oifname "wan0" accept' "$TMP/router-v4.nft" || fail "IPv4-only router forwarding rule missing"
grep -Fq 'meta nfproto ipv4 ct status dnat accept' "$TMP/router-v4.nft" || fail "IPv4-only DNAT rule missing"
grep -Fq 'meta nfproto ipv6 drop' "$TMP/router-v4.nft" || fail "IPv6 forwarding block missing"
[[ $(grep -c 'ip saddr @blocked4 counter drop' "$TMP/router-v4.nft") -ge 2 ]] || fail "blocklist must apply to input and forwarded traffic"
[[ $(grep -c 'ip6 saddr @blocked6 counter drop' "$TMP/router-v4.nft") -ge 2 ]] || fail "IPv6 blocklist must apply to input and forwarded traffic"
if grep -q 'iifname "lan0" oifname "wan0" accept' "$TMP/router-v4.nft" && ! grep -q 'meta nfproto ipv4 iifname "lan0" oifname "wan0" accept' "$TMP/router-v4.nft"; then
  fail "IPv6 forwarding was enabled without opt-in"
fi
pass "IPv4-only router policy"

ENABLE_ANTISPOOF="sim"
ruleset_emit > "$TMP/router-antispoof.nft"
[[ $(grep -c 'fib saddr . iif oif missing drop' "$TMP/router-antispoof.nft") -ge 2 ]] || fail "anti-spoofing must cover input and forwarding"
pass "anti-spoofing covers router forwarding"

PORT_FORWARD="8443:[fd00::10]:443/tcp"
if (config_validate) >/dev/null 2>&1; then
  fail "IPv6 port forwarding accepted while IPv6 router mode is disabled"
fi
ROUTER_IPV6="sim"
config_validate
ruleset_emit > "$TMP/router-dual.nft"
grep -Fq 'dnat ip6 to [fd00::10]:443' "$TMP/router-dual.nft" || fail "IPv6 DNAT rule missing"
grep -Fq 'iifname "lan0" oifname "wan0" accept' "$TMP/router-dual.nft" || fail "dual-stack forwarding rule missing"
pass "dual-stack router and port-forward policy"

config_defaults
TCP_PORTS="70000"
if (config_validate) >/dev/null 2>&1; then
  fail "invalid port accepted"
fi
pass "port range validation"

# Simulate the state layer to verify that a rejected test restores both the
# active nftables table and all persistent files without touching the host.
MOCK_TABLE_PRESENT=1
fw_nft_table_exists() { [[ $MOCK_TABLE_PRESENT == 1 ]]; }
nft() {
  if [[ $1 == "list" ]]; then
    printf 'table inet %s {\n    chain input { type filter hook input priority filter; policy drop; }\n}\n' "$FW_TABLE"
  elif [[ $1 == "-f" ]]; then
    cp -- "$2" "$TMP/rollback-batch.nft"
  else
    return 1
  fi
}
network_snapshot() { printf 'MOCK_SYSCTL=before\n' > "$1/sysctl"; }
network_restore() { [[ -f $1/sysctl ]]; }

mkdir -p "$FW_STATE_DIR" "$FW_RUN_DIR"
printf 'TRUSTED="192.0.2.10"\n' > "$FW_ACTIVE_CONFIG"
printf '192.0.2.20\n' > "$FW_BLOCKLIST"
printf 'IPV4_FORWARD=0\n' > "$FW_STATE_DIR/sysctl.original"
state_snapshot
printf 'TRUSTED="198.51.100.10"\n' > "$FW_ACTIVE_CONFIG"
printf '198.51.100.20\n' > "$FW_BLOCKLIST"
MOCK_TABLE_PRESENT=1
state_rollback
grep -Fqx 'TRUSTED="192.0.2.10"' "$FW_ACTIVE_CONFIG" || fail "active config not restored"
grep -Fqx '192.0.2.20' "$FW_BLOCKLIST" || fail "persistent blocklist not restored"
grep -q "delete table inet $FW_TABLE" "$TMP/rollback-batch.nft" || fail "rollback delete missing"
grep -q "table inet $FW_TABLE" "$TMP/rollback-batch.nft" || fail "rollback table replacement missing"
grep -Fqx 'IPV4_FORWARD=0' "$FW_STATE_DIR/sysctl.original" || fail "original sysctl state not restored"
pass "rollback restores nftables, active config, blocklist and sysctl snapshot"

printf '\nAll unit tests passed.\n'
