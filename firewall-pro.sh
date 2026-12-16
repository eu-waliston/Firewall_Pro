#!/usr/bin/env bash
# Firewall avançado com nftables. Uso: sudo ./firewall-pro.sh ajuda
set -euo pipefail

TABELA="meu_firewall"
CONF="${MFW_CONF:-/etc/meu-firewall.conf}"
LISTA="${MFW_LISTA:-/etc/meu-firewall.bloqueados}"
ATIVO="$CONF.ativo"                                  # confirmada para o boot
SESSAO="${MFW_SESSAO:-/run/meu-firewall.conf}"       # confirmada nesta sessão
DESTINO="/usr/local/sbin/meu-firewall"
SERVICO="/etc/systemd/system/meu-firewall.service"

config_padrao() {
cat <<'EOF'
PORTA_SSH=""              # vazio = detectar; "nao" = fechado
SSH_ORIGENS=""            # ex.: "203.0.113.5, 2001:db8::/64" (vazio = todos)
PORTAS_TCP=""             # ex.: "80, 443"
PORTAS_UDP=""             # ex.: "51820"
CONFIAVEIS=""             # IPv4 ou IPv6 com acesso total
ARMADILHAS="23, 445, 1433, 3389, 5900"  # quem tentar é banido; vazio = desliga
TEMPO_BAN="1h"
ANTISPOOF="nao"           # "sim" pode atrapalhar VPN ou várias placas
SAIDA_RESTRITA="nao"      # "sim" = só sai pelas portas abaixo
SAIDA_TCP="53, 80, 443"
SAIDA_UDP="53, 123, 443"
ROTEADOR="nao"            # "sim" = compartilha a internet (NAT)
WAN="eth0"                # placa da internet
LAN="eth1"                # placa da rede local
ROTEADOR_IPV6="nao"       # "sim" = encaminha IPv6 também
REDIRECIONAR=""           # ex.: "8080:192.168.1.10:80 5000:[fd00::2]:5000/udp"
EOF
}

[[ ${1:-ajuda} != ajuda ]] || { cat <<EOF
Comandos:
  configurar              cria/edita $CONF
  testar                  aplica, reverte em 60s sem confirmação
  instalar                testa e ativa no boot
  bloquear IP|REDE        bloqueio permanente
  desbloquear IP|REDE     remove (e zera os banimentos temporários)
  status | banidos | logs | desligar
  desinstalar [--tudo]    remove o serviço (--tudo apaga a configuração)
EOF
exit 0; }

[[ $EUID -eq 0 ]] || { echo "Execute com sudo." >&2; exit 1; }
command -v nft >/dev/null || { echo "Instale o pacote nftables." >&2; exit 1; }

eval "$(config_padrao)"
FONTE="$CONF"
case ${1:-} in
    aplicar|bloquear|desbloquear)
        if [[ -f $SESSAO ]]; then FONTE="$SESSAO"; elif [[ -f $ATIVO ]]; then FONTE="$ATIVO"; fi ;;
esac
[[ ! -f $FONTE ]] || . "$FONTE"
if [[ -z $PORTA_SSH ]]; then
    PORTA_SSH=$( { sshd -T 2>/dev/null || true; } | awk '/^port /{print $2}' | paste -sd, -)
    PORTA_SSH=${PORTA_SSH:-22}
fi

bloqueios() {   # $1 = 4 ou 6
    [[ -f $LISTA ]] || return 0
    local itens
    if [[ $1 == 6 ]]; then itens=$(grep ':' "$LISTA" | paste -sd, - || true)
    else itens=$(grep -v ':' "$LISTA" | paste -sd, - || true); fi
    [[ -z $itens ]] || echo "elements = { $itens }"
}

familia() {   # familia 4|6 "lista" -> só os endereços daquela família
    local i saida=""
    for i in ${2//,/ }; do
        if [[ $i == *:* ]]; then [[ $1 != 6 ]] || saida+="$i, "
        else [[ $1 != 4 ]] || saida+="$i, "; fi
    done
    echo "${saida%, }"
}

regras() {
    local v4 v6 proto re ssh="" origem="" confia="" tcp="" udp="" trap_="" spoof="" r porta ip destino
    if [[ -z $SSH_ORIGENS ]]; then origem="tcp dport { $PORTA_SSH } accept"
    else
        v4=$(familia 4 "$SSH_ORIGENS"); v6=$(familia 6 "$SSH_ORIGENS")
        [[ -z $v4 ]] || origem="ip saddr { $v4 } tcp dport { $PORTA_SSH } accept"
        [[ -z $v6 ]] || origem+=$'\n'"        ip6 saddr { $v6 } tcp dport { $PORTA_SSH } accept"
    fi
    [[ $PORTA_SSH == nao ]] || ssh="tcp dport { $PORTA_SSH } ct state new add @ssh4 { ip saddr limit rate over 6/minute burst 10 packets } drop
        tcp dport { $PORTA_SSH } ct state new add @ssh6 { ip6 saddr limit rate over 6/minute burst 10 packets } drop
        $origem"
    v4=$(familia 4 "$CONFIAVEIS"); v6=$(familia 6 "$CONFIAVEIS")
    [[ -z $v4 ]] || confia="ip saddr { $v4 } accept"
    [[ -z $v6 ]] || confia+=$'\n'"        ip6 saddr { $v6 } accept"
    [[ -z $PORTAS_TCP ]] || tcp="tcp dport { $PORTAS_TCP } accept"
    [[ -z $PORTAS_UDP ]] || udp="udp dport { $PORTAS_UDP } accept"
    [[ -z $ARMADILHAS ]] || trap_="tcp dport { $ARMADILHAS } tcp flags syn add @banidos4 { ip saddr } drop
        tcp dport { $ARMADILHAS } tcp flags syn add @banidos6 { ip6 saddr } drop"
    [[ $ANTISPOOF != sim ]] || spoof="chain antispoof {
        type filter hook prerouting priority raw; policy accept;
        iif != \"lo\" udp dport != { 67, 547 } fib saddr . iif oif missing drop
    }"

    cat <<EOF
table inet $TABELA
delete table inet $TABELA
table inet $TABELA {
    set bloqueados4 { type ipv4_addr; flags interval; auto-merge; $(bloqueios 4) }
    set bloqueados6 { type ipv6_addr; flags interval; auto-merge; $(bloqueios 6) }
    set banidos4 { type ipv4_addr; flags dynamic, timeout; timeout $TEMPO_BAN; size 65535; }
    set banidos6 { type ipv6_addr; flags dynamic, timeout; timeout $TEMPO_BAN; size 65535; }
    set ssh4 { type ipv4_addr; flags dynamic, timeout; timeout 10m; size 65535; }
    set ssh6 { type ipv6_addr; flags dynamic, timeout; timeout 10m; size 65535; }

    $spoof

    chain filtro_ip {
        ip saddr @bloqueados4 counter drop
        ip6 saddr @bloqueados6 counter drop
        ip saddr @banidos4 counter drop
        ip6 saddr @banidos6 counter drop
    }

    chain entrada {
        type filter hook input priority filter; policy drop;
        iif "lo" accept
        $confia
        jump filtro_ip
        ct state established,related accept
        ct state invalid drop
        tcp flags & (fin|syn) == fin|syn drop
        tcp flags & (syn|rst) == syn|rst drop
        tcp flags & (fin|syn|rst|psh|ack|urg) == 0x0 drop
        icmp type echo-request limit rate over 10/second drop
        icmpv6 type echo-request limit rate over 10/second drop
        ip protocol icmp accept
        meta l4proto ipv6-icmp accept
        ip6 saddr fe80::/10 udp dport 546 accept
EOF
    if [[ $ROTEADOR == sim ]]; then
        echo "        iifname \"$LAN\" udp dport { 53, 67, 547 } accept"
        echo "        iifname \"$LAN\" tcp dport 53 accept"
    fi
    cat <<EOF
        $ssh
        $tcp
        $udp
        $trap_
        limit rate 5/minute log prefix "FW bloqueado: "
        counter
    }
EOF
    if [[ $SAIDA_RESTRITA == sim ]]; then
        cat <<EOF
    chain saida {
        type filter hook output priority filter; policy drop;
        oif "lo" accept
        ct state established,related accept
        meta l4proto { icmp, ipv6-icmp } accept
        udp dport { 67, 547 } accept
        tcp dport { $SAIDA_TCP } accept
        udp dport { $SAIDA_UDP } accept
        limit rate 5/minute log prefix "FW saida: "
        counter reject
    }
EOF
    fi
    if [[ $ROTEADOR == sim ]]; then
        cat <<EOF
    chain encaminhar {
        type filter hook forward priority filter; policy drop;
        jump filtro_ip
        ct state established,related accept
        ct state invalid drop
        meta l4proto ipv6-icmp accept
        iifname "$LAN" oifname "$WAN" accept
        ct status dnat accept
    }
    chain nat_saida {
        type nat hook postrouting priority srcnat;
        oifname "$WAN" masquerade
    }
    chain nat_entrada {
        type nat hook prerouting priority dstnat;
EOF
        re='^([0-9]+):(\[[0-9a-fA-F:]+\]|[0-9.]+):([0-9]+)(/(tcp|udp))?$'
        for r in $REDIRECIONAR; do
            [[ $r =~ $re ]] || { echo "Redirecionamento inválido: $r" >&2; return 1; }
            proto=ip; [[ ${BASH_REMATCH[2]} != \[* ]] || proto=ip6
            echo "        iifname \"$WAN\" ${BASH_REMATCH[5]:-tcp} dport ${BASH_REMATCH[1]} dnat $proto to ${BASH_REMATCH[2]}:${BASH_REMATCH[3]}"
        done
        echo "    }"
    fi
    echo "}"
}

aplicar() {
    regras | nft -f -
    [[ $ROTEADOR == sim ]] || return 0
    sysctl -qw net.ipv4.ip_forward=1
    if [[ $ROTEADOR_IPV6 == sim ]]; then
        sysctl -qw "net.ipv6.conf.$WAN.accept_ra=2" net.ipv6.conf.all.forwarding=1
    fi
}

testar() {
    local anterior fwd fwd6 ra resposta=""
    anterior=$(nft list table inet "$TABELA" 2>/dev/null || true)
    fwd=$(cat /proc/sys/net/ipv4/ip_forward)
    fwd6=$(cat /proc/sys/net/ipv6/conf/all/forwarding 2>/dev/null || echo 0)
    ra=$(cat "/proc/sys/net/ipv6/conf/$WAN/accept_ra" 2>/dev/null || true)
    regras | nft -c -f -
    trap '' HUP INT TERM PIPE
    aplicar
    echo "Regras aplicadas. Abra uma NOVA conexão para testar."
    read -r -t 60 -p "Digite 'sim' em até 60s para manter: " resposta || true
    if [[ $resposta != sim ]]; then
        nft delete table inet "$TABELA"
        [[ -z $anterior ]] || nft -f - <<<"$anterior"
        sysctl -qw net.ipv4.ip_forward="$fwd"
        if [[ $ROTEADOR_IPV6 == sim ]]; then
            sysctl -qw net.ipv6.conf.all.forwarding="$fwd6"
            [[ -z $ra ]] || sysctl -qw "net.ipv6.conf.$WAN.accept_ra=$ra"
        fi
        echo -e "\nRevertido." || true
        exit 1
    fi
    trap - HUP INT TERM PIPE
    salvar_confirmada "$SESSAO"
}

salvar_confirmada() {
    if [[ -f $CONF ]]; then cp "$CONF" "$1"; else config_padrao >"$1"; fi
}

instalar() {
    [[ -d /run/systemd/system ]] || { echo "systemd não encontrado; use 'testar'." >&2; exit 1; }
    testar
    [[ -f $CONF ]] || config_padrao >"$CONF"
    install -m 755 "$0" "$DESTINO"
    cat >"$SERVICO" <<EOF
[Unit]
Description=Meu firewall (nftables)
Wants=network-pre.target
Before=network-pre.target
After=nftables.service
PartOf=nftables.service
ReloadPropagatedFrom=nftables.service

[Service]
Type=oneshot
ExecStart=$DESTINO aplicar
ExecReload=$DESTINO aplicar
RemainAfterExit=yes

[Install]
WantedBy=multi-user.target
EOF
    salvar_confirmada "$ATIVO"
    systemctl daemon-reload && systemctl enable --now meu-firewall.service ||
        { echo "Regras ativas, mas NÃO habilitadas no boot." >&2; exit 2; }
    echo "Instalado."
}

validar_ip() {
    [[ ${1:-} =~ ^[0-9a-fA-F:.]+(/[0-9]{1,3})?$ ]] &&
    { local t=ipv4_addr; [[ $1 != *:* ]] || t=ipv6_addr
      printf 'table inet _v {\n set s {\n type %s\n flags interval\n elements = { %s }\n }\n}\n' "$t" "$1" | nft -c -f - 2>/dev/null; } ||
    { echo "IP ou rede inválida." >&2; exit 1; }
}

recarregar() { ! nft list table inet "$TABELA" &>/dev/null || aplicar; }

case $1 in
    configurar) [[ -f $CONF ]] || config_padrao >"$CONF"; "${EDITOR:-nano}" "$CONF" ;;
    testar)     testar; echo "Ativo até reiniciar." ;;
    instalar)   instalar ;;
    aplicar)    aplicar ;;
    bloquear)   validar_ip "${2:-}"; echo "$2" >>"$LISTA"; recarregar; echo "Bloqueado: $2" ;;
    desbloquear) validar_ip "${2:-}"; [[ ! -f $LISTA ]] || sed -i "\|^${2//./\\.}\$|d" "$LISTA"
                 recarregar; echo "Removido: $2" ;;
    status)     nft list table inet "$TABELA" ;;
    banidos)    nft list set inet "$TABELA" banidos4; nft list set inet "$TABELA" banidos6 ;;
    logs)       journalctl -k --grep "FW " -n 50 --no-pager ;;
    desligar)   nft delete table inet "$TABELA" 2>/dev/null || true
                systemctl disable meu-firewall.service 2>/dev/null || true
                rm -f "$SESSAO"; echo "Desligado." ;;
    desinstalar)
                nft delete table inet "$TABELA" 2>/dev/null || true
                systemctl disable meu-firewall.service 2>/dev/null || true
                rm -f "$SERVICO" "$DESTINO" "$SESSAO"
                [[ ${2:-} != --tudo ]] || rm -f "$CONF" "$ATIVO" "$LISTA"
                systemctl daemon-reload 2>/dev/null || true
                echo "Desinstalado." ;;
    *)          echo "Comando desconhecido. Use: $0 ajuda"; exit 1 ;;
esac
