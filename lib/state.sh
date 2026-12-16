#!/usr/bin/env bash

state_rollback_dir() {
  printf '%s/rollback' "$FW_RUN_DIR"
}

state_snapshot() {
  local dir
  dir=$(state_rollback_dir)
  [[ ! -e $dir ]] || fw_die "Existe um rollback pendente. Execute 'firewall-pro rollback' antes de iniciar outro teste."
  install -d -m 0700 "$dir"

  if fw_nft_table_exists; then
    nft list table inet "$FW_TABLE" > "$dir/rules.nft"
    printf 'present\n' > "$dir/table.present"
  else
    printf 'absent\n' > "$dir/table.present"
  fi
  if [[ -f $FW_STATE_DIR/sysctl.original ]]; then
    install -m 0600 "$FW_STATE_DIR/sysctl.original" "$dir/sysctl.original"
    printf 'present\n' > "$dir/original.present"
  else
    printf 'absent\n' > "$dir/original.present"
  fi
  if [[ -f $FW_ACTIVE_CONFIG ]]; then
    install -m 0640 "$FW_ACTIVE_CONFIG" "$dir/active.conf"
    printf 'present\n' > "$dir/active.present"
  else
    printf 'absent\n' > "$dir/active.present"
  fi
  if [[ -f $FW_BLOCKLIST ]]; then
    install -m 0640 "$FW_BLOCKLIST" "$dir/blocked.list"
    printf 'present\n' > "$dir/blocklist.present"
  else
    printf 'absent\n' > "$dir/blocklist.present"
  fi
  network_snapshot "$dir"
  chmod 0600 "$dir"/*
}

state_rollback() {
  local dir batch
  fw_require_cmd nft
  fw_require_cmd sysctl
  dir=$(state_rollback_dir)
  [[ -d $dir ]] || {
    fw_warn "Nenhum snapshot de rollback encontrado."
    return 0
  }

  fw_log "Restaurando o estado anterior do firewall."
  batch=$(mktemp "$FW_RUN_DIR/restore.XXXXXX")
  chmod 0600 "$batch"

  if fw_nft_table_exists; then
    printf 'delete table inet %s\n' "$FW_TABLE" >> "$batch"
  fi
  if [[ -f $dir/table.present ]] && grep -qx present "$dir/table.present"; then
    [[ -s $dir/rules.nft ]] || {
      rm -f -- "$batch"
      fw_die "Snapshot nftables vazio; não foi possível restaurar."
    }
    cat "$dir/rules.nft" >> "$batch"
  fi

  if [[ -s $batch ]] && ! nft -f "$batch"; then
    rm -f -- "$batch"
    fw_die "Falha ao restaurar a tabela nftables. O snapshot foi preservado para nova tentativa."
  fi
  rm -f -- "$batch"

  network_restore "$dir"
  if [[ -f $dir/original.present ]] && grep -qx present "$dir/original.present"; then
    install -m 0600 "$dir/sysctl.original" "$FW_STATE_DIR/sysctl.original"
  else
    rm -f -- "$FW_STATE_DIR/sysctl.original"
  fi
  if [[ -f $dir/active.present ]] && grep -qx present "$dir/active.present"; then
    install -m 0640 "$dir/active.conf" "$FW_ACTIVE_CONFIG"
  else
    rm -f -- "$FW_ACTIVE_CONFIG"
  fi
  if [[ -f $dir/blocklist.present ]] && grep -qx present "$dir/blocklist.present"; then
    install -m 0640 "$dir/blocked.list" "$FW_BLOCKLIST"
  else
    rm -f -- "$FW_BLOCKLIST"
  fi
  rm -rf -- "$dir"
  fw_log "Rollback concluído."
}
state_schedule_rollback_timer() {
  local executable=$1
  fw_require_cmd systemd-run
  fw_require_cmd systemctl
  systemctl stop firewall-pro-rollback.timer firewall-pro-rollback.service >/dev/null 2>&1 || true
  systemctl reset-failed firewall-pro-rollback.timer firewall-pro-rollback.service >/dev/null 2>&1 || true
  systemd-run --quiet --unit=firewall-pro-rollback --on-active=60s "$executable" rollback --timer
}

state_cancel_rollback_timer() {
  if systemctl is-active --quiet firewall-pro-rollback.timer; then
    systemctl stop firewall-pro-rollback.timer || return 1
  fi
  # If the timer already fired, let its rollback service finish. Never promote
  # the candidate config while a rollback may still be changing the live rules.
  if systemctl is-active --quiet firewall-pro-rollback.service; then
    return 1
  fi
  systemctl reset-failed firewall-pro-rollback.timer firewall-pro-rollback.service >/dev/null 2>&1 || true
  return 0
}

state_test_apply() {
  local executable=$1 rules_file response=""
  fw_require_root
  fw_require_cmd nft
  fw_require_cmd sysctl
  fw_require_cmd systemd-run
  fw_require_cmd systemctl

  state_snapshot
  rules_file=$(mktemp "$FW_RUN_DIR/rules.XXXXXX")
  chmod 0600 "$rules_file"

  if ! ruleset_build_file "$rules_file" || ! ruleset_check "$rules_file"; then
    rm -f -- "$rules_file"
    rm -rf -- "$(state_rollback_dir)"
    fw_warn "Regras inválidas. O firewall ativo não foi alterado."
    return 1
  fi

  if ! state_schedule_rollback_timer "$executable"; then
    rm -f -- "$rules_file"
    rm -rf -- "$(state_rollback_dir)"
    fw_warn "Não foi possível agendar o rollback automático. Nenhuma regra foi aplicada."
    return 1
  fi

  if ! ruleset_apply "$rules_file"; then
    if state_cancel_rollback_timer; then
      state_rollback || true
    else
      fw_warn "O rollback automático já começou após a falha na aplicação."
    fi
    rm -f -- "$rules_file"
    fw_warn "Falha ao aplicar regras."
    return 1
  fi

  if ! network_apply; then
    if state_cancel_rollback_timer; then
      state_rollback || true
    else
      fw_warn "O rollback automático já começou após a falha na configuração de rede."
    fi
    rm -f -- "$rules_file"
    fw_warn "Falha ao aplicar parâmetros de rede."
    return 1
  fi
  rm -f -- "$rules_file"

  printf '\nRegras aplicadas. Teste o acesso em uma segunda sessão.\n'
  if read -r -t 60 -p "Digite CONFIRMAR em até 60 segundos para manter: " response && [[ $response == "CONFIRMAR" ]]; then
    if ! state_cancel_rollback_timer; then
      fw_warn "O rollback já começou ou não pôde ser cancelado. Não promovendo a configuração."
      return 1
    fi
    [[ -d $(state_rollback_dir) ]] || {
      fw_warn "O prazo expirou e o rollback já foi executado. Configuração não promovida."
      return 1
    }
    if ! config_save; then
      state_rollback || true
      fw_warn "Falha ao salvar a configuração confirmada; estado anterior restaurado."
      return 1
    fi
    if ! install -m 0640 "$FW_CONFIG" "$FW_ACTIVE_CONFIG"; then
      state_rollback || true
      fw_warn "Falha ao promover a configuração ativa; estado anterior restaurado."
      return 1
    fi
    rm -rf -- "$(state_rollback_dir)"
    fw_log "Configuração confirmada e marcada como ativa."
    return 0
  fi

  fw_warn "Confirmação ausente ou inválida. Restaurando configuração anterior."
  if state_cancel_rollback_timer; then
    state_rollback
  else
    fw_warn "O rollback automático já está em andamento."
  fi
  return 1
}


state_manual_rollback() {
  if ! state_cancel_rollback_timer; then
    fw_warn "O rollback automático já está em andamento."
    return 1
  fi
  state_rollback
}
