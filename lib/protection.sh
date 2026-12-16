#!/usr/bin/env bash

protection_resolve_ssh_port() {
  if [[ -z $SSH_PORT ]]; then
    SSH_PORT=$(
      if command -v sshd >/dev/null 2>&1; then
        sshd -T 2>/dev/null | awk '$1 == "port" {print $2; exit}'
      fi
    )
    SSH_PORT=${SSH_PORT:-22}
  fi
}

protection_port_set() {
  local value=$1
  value=${value//,/ }
  local item output="" first=1
  for item in $value; do
    [[ $first -eq 1 ]] || output+=", "
    output+="$item"
    first=0
  done
  printf '%s' "$output"
}

protection_source_rules() {
  local list=$1 ports=$2 family4="" family6="" item
  [[ -n $ports ]] || return 0
  if [[ -z $list ]]; then
    printf '        tcp dport { %s } accept\n' "$ports"
    return 0
  fi
  list=${list//,/ }
  for item in $list; do
    if [[ $item == *:* ]]; then
      [[ -z $family6 ]] || family6+=", "
      family6+="$item"
    else
      [[ -z $family4 ]] || family4+=", "
      family4+="$item"
    fi
  done
  [[ -z $family4 ]] || printf '        ip saddr { %s } tcp dport { %s } accept\n' "$family4" "$ports"
  [[ -z $family6 ]] || printf '        ip6 saddr { %s } tcp dport { %s } accept\n' "$family6" "$ports"
}

protection_emit_input_rules() {
  local ssh_ports tcp_ports udp_ports trap_ports
  protection_resolve_ssh_port
  ssh_ports=""
  [[ $SSH_PORT == "nao" ]] || ssh_ports=$(protection_port_set "$SSH_PORT")
  tcp_ports=$(protection_port_set "$TCP_PORTS")
  udp_ports=$(protection_port_set "$UDP_PORTS")
  trap_ports=$(protection_port_set "$TRAP_PORTS")

  if [[ -n $trap_ports ]]; then
    cat <<EOF
        tcp dport { $trap_ports } ct state new ip saddr != @blocked4 add @banned4 { ip saddr timeout $BAN_DURATION } drop
        tcp dport { $trap_ports } ct state new ip6 saddr != @blocked6 add @banned6 { ip6 saddr timeout $BAN_DURATION } drop
EOF
  fi

  if [[ -n $ssh_ports ]]; then
    cat <<EOF
        meta nfproto ipv4 tcp dport { $ssh_ports } ct state new meter ssh_meter4 { ip saddr timeout 10m limit rate over 6/minute burst 10 packets } drop
        meta nfproto ipv6 tcp dport { $ssh_ports } ct state new meter ssh_meter6 { ip6 saddr timeout 10m limit rate over 6/minute burst 10 packets } drop
EOF
    protection_source_rules "$SSH_SOURCES" "$ssh_ports"
    if [[ -n $SSH_SOURCES ]]; then
      printf '        tcp dport { %s } drop\n' "$ssh_ports"
    fi
  fi

  [[ -z $tcp_ports ]] || printf '        tcp dport { %s } accept\n' "$tcp_ports"
  [[ -z $udp_ports ]] || printf '        udp dport { %s } accept\n' "$udp_ports"
}
