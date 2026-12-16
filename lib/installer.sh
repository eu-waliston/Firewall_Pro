#!/usr/bin/env bash

package_apply() {
  fw_require_root
  fw_require_cmd nft
  fw_require_cmd sysctl
  local rules_file
  rules_file=$(mktemp "$FW_RUN_DIR/apply.XXXXXX")
  chmod 0600 "$rules_file"
  if ! ruleset_build_file "$rules_file" || ! ruleset_check "$rules_file"; then
    rm -f -- "$rules_file"
    fw_die "Política inválida; nenhuma regra foi alterada."
  fi
  state_snapshot
  if ! ruleset_apply "$rules_file"; then
    state_rollback || true
    rm -f -- "$rules_file"
    fw_die "Falha ao aplicar a política nftables; estado anterior restaurado."
  fi
  if ! network_apply; then
    state_rollback || true
    rm -f -- "$rules_file"
    fw_die "Falha ao aplicar parâmetros de rede; estado anterior restaurado."
  fi
  rm -f -- "$rules_file"
  rm -rf -- "$(state_rollback_dir)"
  fw_log "Política aplicada."
}

package_install() {
  local legacy_state
  fw_require_root
  fw_require_cmd systemctl
  fw_require_cmd systemd-run
  fw_require_cmd nft
  [[ -d $FW_SOURCE_ROOT/lib && -f $FW_SOURCE_ROOT/bin/firewall-pro ]] || fw_die "Estrutura do projeto não encontrada."
  fw_ensure_dirs
  for manager in ufw.service firewalld.service; do
    if systemctl is-active --quiet "$manager"; then
      fw_die "$manager está ativo. Desative-o manualmente antes de instalar o Firewall Pro; não alteraremos outro gerenciador automaticamente."
    fi
  done
  legacy_state=$(systemctl is-enabled meu-firewall.service 2>/dev/null || true)
  if systemctl is-active --quiet meu-firewall.service || [[ $legacy_state == "enabled" || $legacy_state == "enabled-runtime" ]]; then
    fw_die "O serviço legado meu-firewall.service está ativo/habilitado. Desative-o e remova suas regras antigas antes da migração."
  fi
  if nft list table inet meu_firewall >/dev/null 2>&1; then
    fw_die "A tabela legada inet meu_firewall ainda existe. Desative o firewall antigo antes da migração."
  fi

  install -d -m 0755 /usr/local/sbin /usr/local/lib/firewall-pro
  install -d -m 0755 /usr/local/share/firewall-pro/{bin,lib,tests,docs}
  install -m 0755 "$FW_SOURCE_ROOT/bin/firewall-pro" /usr/local/sbin/firewall-pro
  install -m 0755 "$FW_SOURCE_ROOT/bin/firewall-pro" /usr/local/share/firewall-pro/bin/firewall-pro
  install -m 0644 "$FW_SOURCE_ROOT"/lib/*.sh /usr/local/lib/firewall-pro/
  install -m 0644 "$FW_SOURCE_ROOT"/lib/*.sh /usr/local/share/firewall-pro/lib/
  install -m 0644 "$FW_SOURCE_ROOT"/tests/*.sh /usr/local/share/firewall-pro/tests/
  install -m 0644 "$FW_SOURCE_ROOT"/docs/*.md /usr/local/share/firewall-pro/docs/
  install -m 0644 "$FW_SOURCE_ROOT"/firewall-pro.sh "$FW_SOURCE_ROOT"/firewall-menu.sh /usr/local/share/firewall-pro/
  install -m 0644 "$FW_SOURCE_ROOT"/README.md "$FW_SOURCE_ROOT"/LICENSE /usr/local/share/firewall-pro/
  if [[ ! -f $FW_CONFIG && -f /etc/meu-firewall.conf ]]; then
    install -m 0640 /etc/meu-firewall.conf "$FW_CONFIG"
    fw_log "Configuração legada copiada; as chaves antigas serão normalizadas ao salvar."
  fi
  if [[ ! -f $FW_BLOCKLIST && -f /etc/meu-firewall.bloqueados ]]; then
    install -m 0640 /etc/meu-firewall.bloqueados "$FW_BLOCKLIST"
    policy_load_blocklist
    fw_log "Lista de bloqueios legada migrada."
  fi
  if [[ ! -f $FW_CONFIG ]]; then
    config_defaults
    config_save
  fi
  config_load "$FW_CONFIG"

  cat > /etc/systemd/system/firewall-pro.service <<'EOF'
[Unit]
Description=Firewall Pro (nftables policy manager)
Documentation=https://github.com/eu-waliston/Firewall_Pro
Wants=network-pre.target
After=local-fs.target network-pre.target nftables.service
Before=network.target
ConditionPathExists=/etc/firewall-pro/firewall.conf

[Service]
Type=oneshot
ExecStart=/usr/local/sbin/firewall-pro apply
ExecReload=/usr/local/sbin/firewall-pro apply
ExecStop=/usr/local/sbin/firewall-pro disable
RemainAfterExit=yes

[Install]
WantedBy=multi-user.target
EOF
  chmod 0644 /etc/systemd/system/firewall-pro.service
  systemctl daemon-reload

  fw_log "Arquivos instalados. O teste interativo vai aplicar a política por 60 segundos."
  if ! state_test_apply /usr/local/sbin/firewall-pro; then
    fw_warn "Instalação preparada, mas a política não foi confirmada. O serviço não foi habilitado."
    return 1
  fi
  systemctl enable --now firewall-pro.service
  fw_log "Firewall Pro instalado e habilitado no boot."
}

package_disable() {
  fw_require_root
  if fw_nft_table_exists; then
    nft delete table inet "$FW_TABLE"
  fi
  if [[ -f $FW_STATE_DIR/sysctl.original ]]; then
    network_restore "$FW_STATE_DIR/sysctl.original"
    rm -f -- "$FW_STATE_DIR/sysctl.original"
  fi
  fw_log "Regras do Firewall Pro removidas e parâmetros de rede restaurados."
}

package_uninstall() {
  fw_require_root
  local purge=${1:-}
  if command -v systemctl >/dev/null 2>&1; then
    systemctl disable --now firewall-pro.service >/dev/null 2>&1 || true
    systemctl daemon-reload >/dev/null 2>&1 || true
  fi
  package_disable
  rm -f /etc/systemd/system/firewall-pro.service
  rm -f /usr/local/sbin/firewall-pro
  rm -rf /usr/local/lib/firewall-pro /usr/local/share/firewall-pro
  if [[ $purge == "--purge" ]]; then
    rm -rf /etc/firewall-pro /var/lib/firewall-pro /run/firewall-pro
  fi
  if [[ $purge == "--purge" ]]; then
    fw_log "Firewall Pro removido, incluindo configurações locais."
  else
    fw_log "Firewall Pro removido. Configurações preservadas."
  fi
}
