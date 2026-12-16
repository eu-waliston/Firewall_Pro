#!/usr/bin/env bash

FW_VERSION="0.2.0-dev"
FW_TABLE="firewall_pro"
FW_CONFIG="${FW_CONFIG:-/etc/firewall-pro/firewall.conf}"
FW_BLOCKLIST="${FW_BLOCKLIST:-/etc/firewall-pro/blocked.list}"
FW_STATE_DIR="${FW_STATE_DIR:-/var/lib/firewall-pro}"
FW_ACTIVE_CONFIG="${FW_ACTIVE_CONFIG:-$FW_STATE_DIR/firewall.active.conf}"
FW_RUN_DIR="${FW_RUN_DIR:-/run/firewall-pro}"
FW_LOG_PREFIX="FWPRO "
FW_LOCK_FILE="${FW_LOCK_FILE:-/run/lock/firewall-pro.lock}"

fw_log() { printf '[firewall-pro] %s\n' "$*" >&2; }
fw_warn() { printf '[firewall-pro] WARNING: %s\n' "$*" >&2; }
fw_die() { printf '[firewall-pro] ERROR: %s\n' "$*" >&2; exit 1; }

fw_require_root() {
  [[ ${EUID:-$(id -u)} -eq 0 ]] || fw_die "Execute este comando com sudo/root."
}

fw_require_cmd() {
  command -v "$1" >/dev/null 2>&1 || fw_die "Dependência ausente: $1"
}

fw_ensure_dirs() {
  install -d -m 0750 "$(dirname "$FW_CONFIG")" "$(dirname "$FW_BLOCKLIST")"
  install -d -m 0700 "$FW_STATE_DIR" "$FW_RUN_DIR"
  install -d -m 0755 /run/lock
}

fw_lock() {
  fw_require_cmd flock
  exec 9>"$FW_LOCK_FILE"
  flock -n 9 || fw_die "Outra operação do Firewall Pro está em andamento."
}

fw_bool() {
  [[ $1 == "sim" || $1 == "nao" ]]
}

fw_is_uint() {
  [[ $1 =~ ^[0-9]+$ ]]
}

fw_validate_port_number() {
  local n=$1
  fw_is_uint "$n" || return 1
  (( 10#$n >= 1 && 10#$n <= 65535 ))
}

fw_realpath_self() {
  readlink -f -- "$1"
}

fw_nft_table_exists() {
  nft list table inet "$FW_TABLE" >/dev/null 2>&1
}

fw_cleanup_temp() {
  [[ -z ${FW_TEMP_FILE:-} ]] || rm -f -- "$FW_TEMP_FILE"
}

fw_init_temp() {
  FW_TEMP_FILE=$(mktemp "${TMPDIR:-/tmp}/firewall-pro.XXXXXX")
  chmod 0600 "$FW_TEMP_FILE"
  trap fw_cleanup_temp EXIT
}
