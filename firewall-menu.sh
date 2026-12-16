#!/usr/bin/env bash
# Menu de configuração. Deixe na mesma pasta do firewall-pro.sh.
set -uo pipefail

FW="$(dirname "$(readlink -f "$0")")/firewall-pro.sh"
CONF="/etc/meu-firewall.conf"
LISTA="/etc/meu-firewall.bloqueados"

[[ $EUID -eq 0 ]] || { echo "Execute com sudo." >&2; exit 1; }
[[ -f $FW ]] || { echo "firewall-pro.sh não encontrado." >&2; exit 1; }
command -v whiptail >/dev/null || { echo "Instale: apt install whiptail" >&2; exit 1; }

# chave | descrição | formato aceito
CAMPOS=(
 "PORTA_SSH|Porta SSH (vazio=detectar, nao=fechar)|^(nao|[0-9, ]*)$"
 "SSH_ORIGENS|IPs que podem usar SSH|^[0-9a-fA-F.:/, ]*$"
 "PORTAS_TCP|Portas TCP abertas|^[0-9, -]*$"
 "PORTAS_UDP|Portas UDP abertas|^[0-9, -]*$"
 "CONFIAVEIS|IPs com acesso total|^[0-9a-fA-F.:/, ]*$"
 "ARMADILHAS|Portas armadilha (banem)|^[0-9, -]*$"
 "TEMPO_BAN|Tempo de banimento (ex: 1h)|^[0-9]+[smhd]$"
 "ANTISPOOF|Anti-spoofing|simnao"
 "SAIDA_RESTRITA|Filtrar a saída|simnao"
 "SAIDA_TCP|Saída TCP permitida|^[0-9, -]+$"
 "SAIDA_UDP|Saída UDP permitida|^[0-9, -]+$"
 "ROTEADOR|Modo roteador (NAT)|simnao"
 "WAN|Placa da internet|^[A-Za-z0-9_.-]+$"
 "LAN|Placa da rede local|^[A-Za-z0-9_.-]+$"
  "ROTEADOR_IPV6|Encaminhar IPv6|simnao"
 "REDIRECIONAR|porta:ip:porta[/udp], separados por espaço|^[][0-9a-fA-F.:/ tcpud]*$"
)

eval "$(sed -n '/^config_padrao()/,/^}/p' "$FW")"
eval "$(config_padrao)"
[[ ! -f $CONF ]] || . "$CONF"

ui() { whiptail --title "Meu Firewall" "$@" 3>&1 1>&2 2>&3; }
pausa() { read -r -p "Enter para voltar..." _ || true; }

editar() {
    local chave desc formato novo
    IFS='|' read -r chave desc <<<"$1"
    formato=${desc#*|}; desc=${desc%%|*}
    if [[ $formato == simnao ]]; then
        local padrao=()
        [[ ${!chave} == sim ]] || padrao=(--defaultno)
        if ui "${padrao[@]}" --yes-button Sim --no-button "Não" --yesno "$desc?" 8 60
        then novo=sim; else novo=nao; fi
    else
        novo=$(ui --inputbox "$desc" 10 70 -- "${!chave}") || return 0
        [[ $novo =~ $formato ]] || { ui --msgbox "Valor inválido." 8 40; return 0; }
    fi
    [[ $novo == "${!chave}" ]] || { printf -v "$chave" '%s' "$novo"; MUDOU=1; }
}

salvar_e_aplicar() {
    local copia c chave
    copia=$(mktemp)
    if [[ -f $CONF ]]; then cp "$CONF" "$copia"; else config_padrao >"$copia"; fi
    for c in "${CAMPOS[@]}"; do
        chave=${c%%|*}
        printf '%s="%s"\n' "$chave" "${!chave}"
    done >"$CONF"
    clear
    trap '' HUP INT PIPE    # garante a restauração se a conexão cair
    bash "$FW" instalar; c=$?
    if [[ $c == 0 || $c == 2 ]]; then MUDOU=0    # 2 = ativo, mas fora do boot
    else cp "$copia" "$CONF"; echo "Configuração anterior restaurada."; fi
    trap - HUP INT PIPE
    rm -f "$copia"
    pausa
}

opcoes() {
    local itens c chave resto escolha
    while true; do
        itens=()
        for c in "${CAMPOS[@]}"; do
            chave=${c%%|*}; resto=${c#*|}
            itens+=("$chave" "${resto%%|*}: ${!chave:--}")
        done
        escolha=$(ui --cancel-button Voltar --menu "Escolha o que alterar" 24 78 15 "${itens[@]}") || return 0
        for c in "${CAMPOS[@]}"; do
            [[ ${c%%|*} != "$escolha" ]] || editar "$c"
        done
    done
}

MUDOU=0
while true; do
    op=$(ui --cancel-button Sair --menu "Menu principal" 18 70 8 \
        1 "Configurar opções" \
        2 "Salvar, testar e aplicar" \
        3 "Bloquear IP ou rede" \
        4 "Desbloquear IP ou rede" \
        5 "Ver regras ativas" \
        6 "Ver banidos" \
        7 "Ver logs" \
        8 "Desligar firewall") || {
        [[ $MUDOU == 0 ]] || ui --yesno "Sair e descartar as alterações?" 8 50 || continue
        break; }
    case $op in
        1) opcoes ;;
        2) salvar_e_aplicar ;;
        3) ip=$(ui --inputbox "IP ou rede a bloquear" 9 60) && { clear; bash "$FW" bloquear "$ip"; pausa; } ;;
        4) lista=$(cat "$LISTA" 2>/dev/null || true)
           ip=$(ui --inputbox "Bloqueados:\n${lista:-nenhum}\n\nQual remover?" 20 60) && { clear; bash "$FW" desbloquear "$ip"; pausa; } ;;
        5) clear; bash "$FW" status; pausa ;;
        6) clear; bash "$FW" banidos; pausa ;;
        7) clear; bash "$FW" logs; pausa ;;
        8) ui --defaultno --yesno "Desligar o firewall?" 8 40 && { clear; bash "$FW" desligar; pausa; } ;;
    esac
done
clear
