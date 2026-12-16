#!/usr/bin/env bash

config_defaults() {
  SSH_PORT=""
  SSH_SOURCES=""
  TCP_PORTS=""
  UDP_PORTS=""
  TRUSTED=""
  TRAP_PORTS="23,445,1433,3389,5900"
  BAN_DURATION="1h"
  ENABLE_ANTISPOOF="nao"
  RESTRICT_OUTPUT="nao"
  OUTPUT_TCP="53,80,443"
  OUTPUT_UDP="53,123,443"
  ROUTER="nao"
  WAN_INTERFACE="eth0"
  LAN_INTERFACE="eth1"
  ROUTER_IPV6="nao"
  PORT_FORWARD=""
}

config_set_legacy() {
  local key=$1 value=$2
  case "$key" in
    PORTA_SSH) SSH_PORT=$value ;;
    SSH_ORIGENS) SSH_SOURCES=$value ;;
    PORTAS_TCP) TCP_PORTS=$value ;;
    PORTAS_UDP) UDP_PORTS=$value ;;
    CONFIAVEIS) TRUSTED=$value ;;
    ARMADILHAS) TRAP_PORTS=$value ;;
    TEMPO_BAN) BAN_DURATION=$value ;;
    ANTISPOOF) ENABLE_ANTISPOOF=$value ;;
    SAIDA_RESTRITA) RESTRICT_OUTPUT=$value ;;
    SAIDA_TCP) OUTPUT_TCP=$value ;;
    SAIDA_UDP) OUTPUT_UDP=$value ;;
    ROTEADOR) ROUTER=$value ;;
    WAN) WAN_INTERFACE=$value ;;
    LAN) LAN_INTERFACE=$value ;;
    ROTEADOR_IPV6) ROUTER_IPV6=$value ;;
    REDIRECIONAR) PORT_FORWARD=$value ;;
    *) return 1 ;;
  esac
}

config_assign() {
  local key=$1 value=$2
  case "$key" in
    SSH_PORT|SSH_SOURCES|TCP_PORTS|UDP_PORTS|TRUSTED|TRAP_PORTS|BAN_DURATION|ENABLE_ANTISPOOF|RESTRICT_OUTPUT|OUTPUT_TCP|OUTPUT_UDP|ROUTER|WAN_INTERFACE|LAN_INTERFACE|ROUTER_IPV6|PORT_FORWARD)
      printf -v "$key" '%s' "$value"
      ;;
    PORTA_SSH|SSH_ORIGENS|PORTAS_TCP|PORTAS_UDP|CONFIAVEIS|ARMADILHAS|TEMPO_BAN|ANTISPOOF|SAIDA_RESTRITA|SAIDA_TCP|SAIDA_UDP|ROTEADOR|WAN|LAN|ROTEADOR_IPV6|REDIRECIONAR)
      config_set_legacy "$key" "$value"
      ;;
    *) fw_die "Chave de configuração desconhecida: $key" ;;
  esac
}

config_load() {
  local file=${1:-$FW_CONFIG} line key value
  config_defaults
  [[ -f $file ]] || return 0
  [[ ! -L $file ]] || fw_die "Configuração não pode ser um link simbólico: $file"

  while IFS= read -r line || [[ -n $line ]]; do
    line=${line%%#*}
    [[ $line =~ ^[[:space:]]*$ ]] && continue
    if [[ $line == *=* ]]; then
      key=${line%%=*}
      value=${line#*=}
      key=${key//[[:space:]]/}
      value="${value#"${value%%[![:space:]]*}"}"
      value="${value%"${value##*[![:space:]]}"}"
      if [[ $key =~ ^[A-Z_][A-Z0-9_]*$ && ${#value} -ge 2 && ${value:0:1} == '"' && ${value: -1} == '"' ]]; then
        value=${value:1:${#value}-2}
        [[ $value != *'"'* ]] || fw_die "Aspas internas não são permitidas em $file."
        config_assign "$key" "$value"
      else
        fw_die "Linha inválida em $file: $line"
      fi
    else
      fw_die "Linha inválida em $file: $line"
    fi
  done < "$file"
  config_validate
}

config_validate_port_list() {
  local name=$1 value=$2 item first last
  [[ -z $value ]] && return 0
  [[ $value =~ ^[0-9,[:space:]-]+$ ]] || fw_die "$name contém caracteres inválidos."
  value=${value//,/ }
  for item in $value; do
    if [[ $item == *-* ]]; then
      first=${item%-*}
      last=${item#*-}
      fw_validate_port_number "$first" || fw_die "Porta inválida em $name: $item"
      fw_validate_port_number "$last" || fw_die "Porta inválida em $name: $item"
      (( 10#$first < 10#$last )) || fw_die "Intervalo inválido em $name: $item"
    else
      fw_validate_port_number "$item" || fw_die "Porta inválida em $name: $item"
    fi
  done
}

config_validate_address_list() {
  local name=$1 value=$2 item
  [[ -z $value ]] && return 0
  [[ $value =~ ^[0-9a-fA-F:./,[:space:]]+$ ]] || fw_die "$name contém caracteres inválidos."
  value=${value//,/ }
  for item in $value; do
    [[ $item != */*/* && $item != ::::* ]] || fw_die "Endereço/rede inválido em $name: $item"
  done
}

config_validate() {
  local key item external_port internal_port forward_host
  [[ -z $SSH_PORT || $SSH_PORT == "nao" ]] || config_validate_port_list SSH_PORT "$SSH_PORT"
  config_validate_address_list SSH_SOURCES "$SSH_SOURCES"
  config_validate_port_list TCP_PORTS "$TCP_PORTS"
  config_validate_port_list UDP_PORTS "$UDP_PORTS"
  config_validate_address_list TRUSTED "$TRUSTED"
  config_validate_port_list TRAP_PORTS "$TRAP_PORTS"
  config_validate_port_list OUTPUT_TCP "$OUTPUT_TCP"
  config_validate_port_list OUTPUT_UDP "$OUTPUT_UDP"

  [[ $BAN_DURATION =~ ^[0-9]+[smhd]$ ]] || fw_die "BAN_DURATION deve usar s, m, h ou d (ex.: 1h)."
  for key in ENABLE_ANTISPOOF RESTRICT_OUTPUT ROUTER ROUTER_IPV6; do
    fw_bool "${!key}" || fw_die "$key deve ser 'sim' ou 'nao'."
  done
  for key in WAN_INTERFACE LAN_INTERFACE; do
    [[ ${!key} =~ ^[A-Za-z0-9_.:-]{1,15}$ ]] || fw_die "$key contém nome de interface inválido."
  done
  [[ $WAN_INTERFACE != "$LAN_INTERFACE" ]] || fw_die "WAN_INTERFACE e LAN_INTERFACE devem ser diferentes."
  [[ $ROUTER_IPV6 != "sim" || $ROUTER == "sim" ]] || fw_die "ROUTER_IPV6 requer ROUTER=sim."

  if [[ -n $PORT_FORWARD ]]; then
    [[ $ROUTER == "sim" ]] || fw_die "PORT_FORWARD requer ROUTER=sim."
    for item in $PORT_FORWARD; do
      [[ $item =~ ^([0-9]{1,5}):(\[[0-9a-fA-F:.]+\]|[0-9a-fA-F:.]+):([0-9]{1,5})(/(tcp|udp))?$ ]] || fw_die "Redirecionamento inválido: $item"
      external_port=${BASH_REMATCH[1]}
      forward_host=${BASH_REMATCH[2]}
      internal_port=${BASH_REMATCH[3]}
      fw_validate_port_number "$external_port" || fw_die "Porta de origem inválida: $item"
      fw_validate_port_number "$internal_port" || fw_die "Porta de destino inválida: $item"

      if [[ $forward_host == \[* ]]; then
        [[ ${forward_host: -1} == "]" ]] || fw_die "Destino IPv6 deve estar entre colchetes: $item"
        [[ $ROUTER_IPV6 == "sim" ]] || fw_die "Destino IPv6 requer ROUTER_IPV6=sim: $item"
      elif [[ $forward_host == *:* ]]; then
        fw_die "Destino IPv6 deve estar entre colchetes: $item"
      fi
    done
  fi
  return 0
}

config_save() {
  local file=${1:-$FW_CONFIG} dir
  dir=$(dirname "$file")
  install -d -m 0750 "$dir"
  config_validate
  {
    printf '# Firewall Pro configuration v2\n'
    printf 'SSH_PORT="%s"\n' "$SSH_PORT"
    printf 'SSH_SOURCES="%s"\n' "$SSH_SOURCES"
    printf 'TCP_PORTS="%s"\n' "$TCP_PORTS"
    printf 'UDP_PORTS="%s"\n' "$UDP_PORTS"
    printf 'TRUSTED="%s"\n' "$TRUSTED"
    printf 'TRAP_PORTS="%s"\n' "$TRAP_PORTS"
    printf 'BAN_DURATION="%s"\n' "$BAN_DURATION"
    printf 'ENABLE_ANTISPOOF="%s"\n' "$ENABLE_ANTISPOOF"
    printf 'RESTRICT_OUTPUT="%s"\n' "$RESTRICT_OUTPUT"
    printf 'OUTPUT_TCP="%s"\n' "$OUTPUT_TCP"
    printf 'OUTPUT_UDP="%s"\n' "$OUTPUT_UDP"
    printf 'ROUTER="%s"\n' "$ROUTER"
    printf 'WAN_INTERFACE="%s"\n' "$WAN_INTERFACE"
    printf 'LAN_INTERFACE="%s"\n' "$LAN_INTERFACE"
    printf 'ROUTER_IPV6="%s"\n' "$ROUTER_IPV6"
    printf 'PORT_FORWARD="%s"\n' "$PORT_FORWARD"
  } > "${file}.tmp"
  chmod 0640 "${file}.tmp"
  mv -f -- "${file}.tmp" "$file"
}

config_show() {
  local key
  for key in SSH_PORT SSH_SOURCES TCP_PORTS UDP_PORTS TRUSTED TRAP_PORTS BAN_DURATION ENABLE_ANTISPOOF RESTRICT_OUTPUT OUTPUT_TCP OUTPUT_UDP ROUTER WAN_INTERFACE LAN_INTERFACE ROUTER_IPV6 PORT_FORWARD; do
    printf '%-20s %s\n' "$key" "${!key}"
  done
}
