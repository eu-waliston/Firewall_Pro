#!/usr/bin/env bash
# Testa o firewall com tráfego real em redes isoladas (não altera a rede do host).
# Uso: sudo bash testes.sh   (precisa de iproute2, nftables e python3)
set -u
cd "$(dirname "$0")"
T=$(mktemp -d); F=0
export MFW_CONF=$T/conf MFW_LISTA=$T/lista MFW_SESSAO=$T/sessao
S() { ip netns exec mfw-srv "$@"; }
C() { ip netns exec mfw-cli "$@"; }
limpar() { for n in mfw-srv mfw-cli; do ip netns pids $n 2>/dev/null | xargs -r kill; ip netns del $n 2>/dev/null; done; rm -rf "$T"; }
trap limpar EXIT
ip netns add mfw-srv && ip netns add mfw-cli || exit 1
ip link add v0 netns mfw-srv type veth peer name v1 netns mfw-cli
S ip addr add 10.77.0.1/24 dev v0; C ip addr add 10.77.0.2/24 dev v1
S ip link set v0 up; S ip link set lo up; C ip link set v1 up
for p in 80 8000; do S python3 -m http.server $p >/dev/null 2>&1 & done
sleep 1
conecta() { C timeout 2 bash -c "exec 3<>/dev/tcp/10.77.0.1/$1" 2>/dev/null; }
ok() { echo "OK    $1"; }; falha() { echo "FALHA $1"; F=1; }
sim()  { if conecta "$1"; then ok "$2"; else falha "$2"; fi; }
nao()  { if conecta "$1"; then falha "$2"; else ok "$2"; fi; }
FW() { S bash firewall-pro.sh "$@" >/dev/null; }

echo 'PORTAS_TCP="80"' >"$MFW_CONF"
echo sim | FW testar
sim 80   "porta liberada responde"
nao 8000 "porta fechada é bloqueada"
echo 'PORTAS_TCP="80, 8000"' >"$MFW_CONF"
FW bloquear 192.0.2.1
nao 8000 "bloquear não aplica configuração não testada"
FW bloquear 10.77.0.2
nao 80   "IP bloqueado não conecta"
FW desbloquear 10.77.0.2
sim 80   "IP desbloqueado volta a conectar"
echo nao | FW testar
nao 8000 "sem confirmação, as regras são revertidas"
conecta 23
nao 80   "porta armadilha bane a origem"
exit $F
