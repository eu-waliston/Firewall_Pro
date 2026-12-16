#!/usr/bin/env bash

ruleset_emit_address_sets() {
  local blocked4 blocked6
  blocked4=$(policy_elements ipv4_addr)
  blocked6=$(policy_elements ipv6_addr)
  printf '    set blocked4 { type ipv4_addr; flags interval; auto-merge;'
  [[ -z $blocked4 ]] || printf ' elements = { %s };' "$blocked4"
  printf ' }\n'
  printf '    set blocked6 { type ipv6_addr; flags interval; auto-merge;'
  [[ -z $blocked6 ]] || printf ' elements = { %s };' "$blocked6"
  printf ' }\n'
  printf '    set banned4 { type ipv4_addr; flags dynamic,timeout; timeout %s; size 65535; }\n' "$BAN_DURATION"
  printf '    set banned6 { type ipv6_addr; flags dynamic,timeout; timeout %s; size 65535; }\n' "$BAN_DURATION"
}

ruleset_emit_trusted_rules() {
  local list=$TRUSTED item family4="" family6=""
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
  [[ -z $family4 ]] || printf '        ip saddr { %s } accept\n' "$family4"
  [[ -z $family6 ]] || printf '        ip6 saddr { %s } accept\n' "$family6"
}

ruleset_emit_output_chain() {
  local tcp udp
  [[ $RESTRICT_OUTPUT == "sim" ]] || return 0
  tcp=$(protection_port_set "$OUTPUT_TCP")
  udp=$(protection_port_set "$OUTPUT_UDP")
  cat <<EOF
    chain output {
        type filter hook output priority filter; policy drop;
        oifname "lo" accept
        ct state invalid drop
        ct state established,related accept
        meta l4proto { icmp, ipv6-icmp } accept
        udp dport { 67, 68, 546, 547 } accept
EOF
  [[ -z $tcp ]] || printf '        tcp dport { %s } accept\n' "$tcp"
  [[ -z $udp ]] || printf '        udp dport { %s } accept\n' "$udp"
  cat <<EOF
        limit rate 5/minute log prefix "FWPRO output: "
        counter drop
    }
EOF
}

ruleset_emit_router_chains() {
  local item source_port host target_port protocol family dnat_target
  [[ $ROUTER == "sim" ]] || return 0
  cat <<EOF
    chain forward {
        type filter hook forward priority filter; policy drop;
        ct state invalid drop
        ip saddr @blocked4 counter drop
        ip6 saddr @blocked6 counter drop
        ip saddr @banned4 counter drop
        ip6 saddr @banned6 counter drop
EOF
  if [[ $ENABLE_ANTISPOOF == "sim" ]]; then
    printf '        fib saddr . iif oif missing drop\n'
  fi
  if [[ $ROUTER_IPV6 != "sim" ]]; then
    printf '        meta nfproto ipv6 drop\n'
  fi
  cat <<EOF
        ct state established,related accept
EOF
  if [[ $ROUTER_IPV6 == "sim" ]]; then
    printf '        iifname "%s" oifname "%s" accept\n' "$LAN_INTERFACE" "$WAN_INTERFACE"
  else
    printf '        meta nfproto ipv4 iifname "%s" oifname "%s" accept\n' "$LAN_INTERFACE" "$WAN_INTERFACE"
  fi
  if [[ $ROUTER_IPV6 == "sim" ]]; then
    printf '        ct status dnat accept\n'
  else
    printf '        meta nfproto ipv4 ct status dnat accept\n'
  fi
  cat <<EOF
        limit rate 5/minute log prefix "FWPRO forward: "
        counter drop
    }

    chain prerouting_nat {
        type nat hook prerouting priority dstnat; policy accept;
EOF
  for item in $PORT_FORWARD; do
    [[ $item =~ ^([0-9]{1,5}):(\[[0-9a-fA-F:.]+\]|[0-9a-fA-F:.]+):([0-9]{1,5})(/(tcp|udp))?$ ]] || fw_die "Redirecionamento inválido: $item"
    source_port=${BASH_REMATCH[1]}
    host=${BASH_REMATCH[2]}
    target_port=${BASH_REMATCH[3]}
    protocol=${BASH_REMATCH[5]:-tcp}
    family=ip
    if [[ $host == \[*\] ]]; then
      host=${host:1:${#host}-2}
      family=ip6
      dnat_target="[$host]:$target_port"
    else
      dnat_target="$host:$target_port"
    fi
    printf '        iifname "%s" %s dport %s dnat %s to %s\n' "$WAN_INTERFACE" "$protocol" "$source_port" "$family" "$dnat_target"
  done
  cat <<EOF
    }

    chain postrouting_nat {
        type nat hook postrouting priority srcnat; policy accept;
EOF
  if [[ $ROUTER_IPV6 == "sim" ]]; then
    printf '        oifname "%s" masquerade\n' "$WAN_INTERFACE"
  else
    printf '        meta nfproto ipv4 oifname "%s" masquerade\n' "$WAN_INTERFACE"
  fi
  cat <<EOF
    }
EOF
}

ruleset_emit() {
  config_validate
  policy_load_blocklist
  protection_resolve_ssh_port

  cat <<EOF
table inet $FW_TABLE {
EOF
  ruleset_emit_address_sets
  cat <<EOF

    chain input {
        type filter hook input priority filter; policy drop;
        iifname "lo" accept
        ct state invalid drop
EOF
  # Explicit deny rules precede allow-list entries.
  cat <<EOF
        ip saddr @blocked4 counter drop
        ip6 saddr @blocked6 counter drop
        ip saddr @banned4 counter drop
        ip6 saddr @banned6 counter drop
EOF
  if [[ $ENABLE_ANTISPOOF == "sim" ]]; then
    printf '        fib saddr . iif oif missing drop\n'
  fi
  ruleset_emit_trusted_rules
  cat <<EOF
        ct state established,related accept
        ip protocol icmp icmp type echo-request limit rate over 10/second drop
        ip protocol icmp accept
        meta l4proto ipv6-icmp icmpv6 type { destination-unreachable, packet-too-big, time-exceeded, parameter-problem, nd-neighbor-solicit, nd-neighbor-advert, nd-router-solicit, nd-router-advert } accept
        ip6 saddr fe80::/10 udp dport 546 accept
EOF
  protection_emit_input_rules
  cat <<EOF
        limit rate 5/minute log prefix "FWPRO input: "
        counter drop
    }
EOF
  ruleset_emit_output_chain
  ruleset_emit_router_chains
  printf '}\n'
}

ruleset_build_file() {
  local target=$1
  : > "$target"
  chmod 0600 "$target"
  if fw_nft_table_exists; then
    printf 'delete table inet %s\n' "$FW_TABLE" >> "$target"
  fi
  ruleset_emit >> "$target"
}

ruleset_check() {
  local target=$1
  nft -c -f "$target"
}

ruleset_apply() {
  local target=$1
  nft -f "$target"
}
