#!/usr/bin/env bash

tui_require() {
  fw_require_cmd whiptail
}

tui_pause() {
  read -r -p "Pressione Enter para continuar..." _
}

tui_main() {
  tui_require
  local choice value key label
  while true; do
    choice=$(whiptail --title "Firewall Pro" --menu "Administração local" 18 72 8 \
      "1" "Visualizar política ativa" \
      "2" "Editar configuração" \
      "3" "Testar e aplicar (rollback em 60s)" \
      "4" "Bloquear endereço/rede" \
      "5" "Desbloquear endereço/rede" \
      "6" "Eventos de segurança" \
      "7" "Diagnóstico" \
      "8" "Sair" 3>&1 1>&2 2>&3) || return 0
    case "$choice" in
      1)
        clear
        audit_status
        tui_pause
        ;;
      2)
        config_load
        for key in SSH_PORT SSH_SOURCES TCP_PORTS UDP_PORTS TRUSTED TRAP_PORTS BAN_DURATION ENABLE_ANTISPOOF RESTRICT_OUTPUT OUTPUT_TCP OUTPUT_UDP ROUTER WAN_INTERFACE LAN_INTERFACE ROUTER_IPV6 PORT_FORWARD; do
          label=${key//_/ }
          value=$(whiptail --title "Firewall Pro - Configuração" --inputbox "$label" 10 72 "${!key}" 3>&1 1>&2 2>&3) || break
          printf -v "$key" '%s' "$value"
        done
        config_validate
        config_save
        ;;
      3)
        config_load
        clear
        if ! state_test_apply "$FW_EXEC"; then
          whiptail --title "Firewall Pro" --msgbox "A política não foi confirmada e o estado anterior foi restaurado." 8 68 || true
        fi
        tui_pause
        ;;
      4)
        value=$(whiptail --inputbox "IP, IPv6 ou rede CIDR a bloquear" 9 68 3>&1 1>&2 2>&3) || continue
        fw_live_policy_change block "$value"
        ;;
      5)
        value=$(whiptail --inputbox "IP, IPv6 ou rede CIDR a desbloquear" 9 68 3>&1 1>&2 2>&3) || continue
        fw_live_policy_change unblock "$value"
        ;;
      6)
        clear
        audit_events 100
        tui_pause
        ;;
      7)
        clear
        audit_diagnostics
        tui_pause
        ;;
      8) return 0 ;;
    esac
  done
}
