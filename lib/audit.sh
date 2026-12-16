#!/usr/bin/env bash

audit_status() {
  printf 'Firewall Pro %s\n' "$FW_VERSION"
  printf 'Tabela: %s\n' "$FW_TABLE"
  if fw_nft_table_exists; then
    printf 'Firewall: ativo\n'
  else
    printf 'Firewall: inativo\n'
  fi
  if command -v systemctl >/dev/null 2>&1; then
    printf 'Serviço: %s\n' "$(systemctl is-active firewall-pro.service 2>/dev/null || printf inactive)"
    printf 'Inicialização: %s\n' "$(systemctl is-enabled firewall-pro.service 2>/dev/null || printf disabled)"
  fi
  network_status
  printf '\n'
  if fw_nft_table_exists; then
    nft list table inet "$FW_TABLE"
  fi
}

audit_counters() {
  fw_nft_table_exists || fw_die "A tabela do Firewall Pro não está ativa."
  nft -a list table inet "$FW_TABLE"
}

audit_events() {
  fw_require_cmd journalctl
  journalctl -k --grep="FWPRO" -n "${1:-100}" --no-pager
}

audit_follow() {
  fw_require_cmd journalctl
  journalctl -k --grep="FWPRO" -f
}

audit_diagnostics() {
  printf '%-24s %s\n' "Kernel" "$(uname -r)"
  printf '%-24s %s\n' "nftables" "$(nft --version 2>/dev/null || printf unavailable)"
  printf '%-24s %s\n' "systemd" "$(systemctl --version 2>/dev/null | head -n1 || printf unavailable)"
  printf '%-24s %s\n' "iproute2" "$(ip -Version 2>/dev/null | head -n1 || printf unavailable)"
  printf '\n'
  if fw_nft_table_exists; then
    nft list table inet "$FW_TABLE"
  else
    printf 'Tabela do Firewall Pro ausente.\n'
  fi
  printf '\n'
  systemctl status firewall-pro.service --no-pager 2>&1 || true
}
