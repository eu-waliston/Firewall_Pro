#!/usr/bin/env bash

policy_load_blocklist() {
  [[ -f $FW_BLOCKLIST ]] || return 0
  [[ ! -L $FW_BLOCKLIST ]] || fw_die "Lista de bloqueio não pode ser link simbólico."
  local line
  while IFS= read -r line || [[ -n $line ]]; do
    line=${line%%#*}
    line=${line//[[:space:]]/}
    [[ -z $line ]] && continue
    [[ $line =~ ^[0-9a-fA-F:.]+(/[0-9]{1,3})?$ ]] || fw_die "Entrada inválida na lista de bloqueio: $line"
  done < "$FW_BLOCKLIST"
}

policy_block() {
  local address=${1:-}
  [[ $address =~ ^[0-9a-fA-F:.]+(/[0-9]{1,3})?$ ]] || fw_die "Informe um IPv4, IPv6 ou CIDR válido."
  policy_load_blocklist
  touch "$FW_BLOCKLIST"
  if grep -Fqx -- "$address" "$FW_BLOCKLIST"; then
    fw_log "$address já está bloqueado."
    return 0
  fi
  printf '%s\n' "$address" >> "$FW_BLOCKLIST"
}

policy_unblock() {
  local address=${1:-} temp
  [[ $address =~ ^[0-9a-fA-F:.]+(/[0-9]{1,3})?$ ]] || fw_die "Informe um IPv4, IPv6 ou CIDR válido."
  policy_load_blocklist
  [[ -f $FW_BLOCKLIST ]] || return 0
  temp=$(mktemp "${FW_BLOCKLIST}.XXXXXX")
  grep -Fvx -- "$address" "$FW_BLOCKLIST" > "$temp" || true
  chmod 0640 "$temp"
  mv -f -- "$temp" "$FW_BLOCKLIST"
}

policy_elements() {
  local family=$1 line output="" first=1
  [[ -f $FW_BLOCKLIST ]] || return 0
  while IFS= read -r line || [[ -n $line ]]; do
    line=${line%%#*}
    line=${line//[[:space:]]/}
    [[ -z $line ]] && continue
    if [[ $family == ipv4_addr && $line != *:* ]]; then
      [[ $first -eq 1 ]] || output+=", "
      output+="$line"
      first=0
    elif [[ $family == ipv6_addr && $line == *:* ]]; then
      [[ $first -eq 1 ]] || output+=", "
      output+="$line"
      first=0
    fi
  done < "$FW_BLOCKLIST"
  printf '%s' "$output"
}

policy_list() {
  if [[ -f $FW_BLOCKLIST ]]; then
    sed '/^[[:space:]]*#/d; /^[[:space:]]*$/d' "$FW_BLOCKLIST"
  else
    printf 'Nenhum endereço bloqueado.\n'
  fi
}

policy_profile_dir() {
  printf '%s/profiles' "$FW_STATE_DIR"
}

policy_profile_save() {
  local name=${1:-}
  [[ $name =~ ^[A-Za-z0-9][A-Za-z0-9_-]{0,31}$ ]] || fw_die "Nome de perfil inválido."
  config_save "$(policy_profile_dir)/${name}.conf"
  fw_log "Perfil salvo: $name"
}

policy_profile_list() {
  local file
  shopt -s nullglob
  for file in "$(policy_profile_dir)"/*.conf; do
    basename "$file" .conf
  done
  shopt -u nullglob
}

policy_profile_apply() {
  local name=${1:-} file
  [[ $name =~ ^[A-Za-z0-9][A-Za-z0-9_-]{0,31}$ ]] || fw_die "Nome de perfil inválido."
  file="$(policy_profile_dir)/${name}.conf"
  [[ -f $file ]] || fw_die "Perfil não encontrado: $name"
  config_load "$file"
  config_save
  fw_log "Perfil copiado para a configuração ativa. Use 'test' para aplicar com rollback."
}
