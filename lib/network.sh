#!/usr/bin/env bash

network_snapshot() {
  local dir=$1
  {
    printf 'WAN_INTERFACE=%s\n' "$WAN_INTERFACE"
    printf 'IPV4_FORWARD=%s\n' "$(cat /proc/sys/net/ipv4/ip_forward)"
    printf 'IPV6_FORWARD=%s\n' "$(cat /proc/sys/net/ipv6/conf/all/forwarding 2>/dev/null || printf 0)"
    printf 'WAN_ACCEPT_RA=%s\n' "$(cat "/proc/sys/net/ipv6/conf/${WAN_INTERFACE}/accept_ra" 2>/dev/null || printf 0)"
  } > "$dir/sysctl"
  chmod 0600 "$dir/sysctl"
}

network_restore() {
  local source=$1 key value restore_interface=${WAN_INTERFACE:-eth0}
  [[ -d $source ]] && source="$source/sysctl"
  [[ -f $source ]] || return 0
  while IFS='=' read -r key value; do
    case "$key" in
      WAN_INTERFACE) restore_interface=$value ;;
      IPV4_FORWARD) sysctl -qw "net.ipv4.ip_forward=$value" ;;
      IPV6_FORWARD) sysctl -qw "net.ipv6.conf.all.forwarding=$value" ;;
      WAN_ACCEPT_RA)
        [[ -n $restore_interface ]] && sysctl -qw "net.ipv6.conf.${restore_interface}.accept_ra=$value" 2>/dev/null || true
        ;;
    esac
  done < "$source"
}

network_restore_ipv6() {
  local source=$1 key value restore_interface=${WAN_INTERFACE:-eth0}
  [[ -d $source ]] && source="$source/sysctl"
  [[ -f $source ]] || return 0
  while IFS='=' read -r key value; do
    case "$key" in
      WAN_INTERFACE) restore_interface=$value ;;
      IPV6_FORWARD) sysctl -qw "net.ipv6.conf.all.forwarding=$value" ;;
      WAN_ACCEPT_RA)
        [[ -n $restore_interface ]] && sysctl -qw "net.ipv6.conf.${restore_interface}.accept_ra=$value" 2>/dev/null || true
        ;;
    esac
  done < "$source"
}

network_apply() {
  if [[ $ROUTER == "sim" ]]; then
    network_capture_original
    sysctl -qw net.ipv4.ip_forward=1
    if [[ $ROUTER_IPV6 == "sim" ]]; then
      sysctl -qw "net.ipv6.conf.${WAN_INTERFACE}.accept_ra=2"
      sysctl -qw net.ipv6.conf.all.forwarding=1
    else
      network_restore_ipv6 "$FW_STATE_DIR/sysctl.original"
    fi
  else
    local original="$FW_STATE_DIR/sysctl.original"
    if [[ -f $original ]]; then
      network_restore "$original"
      rm -f -- "$original"
    fi
  fi
}

network_capture_original() {
  local original="$FW_STATE_DIR/sysctl.original" snapshot_dir
  [[ -f $original ]] && return 0
  snapshot_dir=$(mktemp -d "$FW_RUN_DIR/network.XXXXXX")
  network_snapshot "$snapshot_dir"
  install -m 0600 "$snapshot_dir/sysctl" "$original"
  rm -rf -- "$snapshot_dir"
}

network_status() {
  printf 'IPv4 forwarding: %s\n' "$(cat /proc/sys/net/ipv4/ip_forward)"
  printf 'IPv6 forwarding: %s\n' "$(cat /proc/sys/net/ipv6/conf/all/forwarding 2>/dev/null || printf unknown)"
}
