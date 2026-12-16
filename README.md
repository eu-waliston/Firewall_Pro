# 🛡️ Meu Firewall

Firewall para Linux baseado em **nftables**, escrito em Bash, com menu de configuração no terminal. Bloqueia toda entrada não autorizada e desfaz as alterações se você não confirmar que continua com acesso.

## Sumário

- [Recursos](#recursos)
- [Arquivos](#arquivos)
- [Requisitos](#requisitos)
- [Instalação rápida](#instalação-rápida)
- [Uso pela linha de comando](#uso-pela-linha-de-comando)
- [Configuração](#configuração)
- [Exemplos](#exemplos)
- [Como funciona](#como-funciona)
- [Solução de problemas](#solução-de-problemas)
- [Desinstalação](#desinstalação)
- [Limitações](#limitações)

## Recursos

- Política padrão de **bloqueio na entrada**
- **Reversão automática** em 60 segundos sem confirmação
- Limite de tentativas de SSH por IP
- Banimento temporário de quem tenta portas "armadilha"
- Lista de bloqueio permanente (IPv4, IPv6 e redes)
- Proteção contra pacotes TCP malformados e excesso de ping
- Anti-spoofing, filtro de saída e modo roteador (NAT) opcionais
- Menu interativo com `whiptail`, utilizável por SSH

## Arquivos

| Arquivo | Descrição |
|---|---|
| `firewall-pro.sh` | Firewall principal |
| `firewall-menu.sh` | Menu de configuração (precisa do `firewall-pro.sh` na mesma pasta) |
| `testes.sh` | Testes com tráfego real em redes isoladas (`sudo bash testes.sh`) |
| `firewall.sh` | Versão básica e independente, para estudo ou uso simples |

> ⚠️ `firewall.sh` e `firewall-pro.sh` usam a mesma tabela e o mesmo serviço. Use apenas um deles.

## Requisitos

- Linux com nftables (NAT em tabelas `inet` exige kernel 5.2 ou mais novo)
- Acesso root
- systemd, para ativar no boot e consultar os logs
- `whiptail`, para o menu

```bash
# Debian / Ubuntu
sudo apt install nftables whiptail

# Fedora
sudo dnf install nftables newt
```

Desative outros gerenciadores de firewall para evitar conflitos:

```bash
sudo ufw disable
sudo systemctl disable --now firewalld
```

## Instalação rápida

```bash
git clone https://github.com/SEU_USUARIO/meu-firewall.git
cd meu-firewall
sudo bash firewall-menu.sh
```

No menu, ajuste as opções e escolha **Salvar, testar e aplicar**. Em um servidor remoto, abra uma **segunda conexão SSH** antes de digitar `sim`.

## Uso pela linha de comando

| Comando | O que faz |
|---|---|
| `sudo bash firewall-pro.sh ajuda` | Mostra os comandos |
| `... configurar` | Cria ou edita o arquivo de configuração |
| `... testar` | Aplica até o próximo boot, com reversão automática |
| `... instalar` | Testa e ativa no boot |
| `... bloquear IP` | Bloqueia um IP ou rede |
| `... desbloquear IP` | Remove da lista e zera os banimentos temporários |
| `... status` | Mostra as regras ativas |
| `... banidos` | Mostra os IPs banidos temporariamente |
| `... logs` | Mostra os últimos pacotes bloqueados |
| `... desinstalar [--tudo]` | Remove o serviço; `--tudo` apaga a configuração |
| `... desligar` | Remove as regras e desativa no boot |

`bloquear` e `desbloquear` usam a última configuração confirmada, nunca uma edição ainda não testada.

## Configuração

Arquivo: `/etc/meu-firewall.conf`. Listas de portas e IPs são separadas por vírgula.

| Opção | Padrão | Descrição |
|---|---|---|
| `PORTA_SSH` | vazio | Vazio detecta a porta; `nao` não libera o SSH |
| `SSH_ORIGENS` | vazio | IPv4/IPv6 que podem usar SSH (vazio = todos) |
| `PORTAS_TCP` | vazio | Portas TCP abertas |
| `PORTAS_UDP` | vazio | Portas UDP abertas |
| `CONFIAVEIS` | vazio | IPv4/IPv6 com acesso total |
| `ARMADILHAS` | `23, 445, 1433, 3389, 5900` | Portas que banem quem tentar |
| `TEMPO_BAN` | `1h` | Duração do banimento |
| `ANTISPOOF` | `nao` | Descarta origem incompatível com a placa |
| `SAIDA_RESTRITA` | `nao` | Limita as conexões de saída |
| `SAIDA_TCP` | `53, 80, 443` | Saída TCP permitida |
| `SAIDA_UDP` | `53, 123, 443` | Saída UDP permitida |
| `ROTEADOR` | `nao` | Ativa o NAT |
| `WAN` | `eth0` | Interface da internet |
| `LAN` | `eth1` | Interface da rede local |
| `ROTEADOR_IPV6` | `nao` | Encaminha também IPv6 (com NAT) |
| `REDIRECIONAR` | vazio | `porta:ip:porta[/udp]`, separados por espaço; IPv6 entre colchetes |

Os nomes das interfaces podem ser vistos com `ip link`.

## Exemplos

**Servidor web com SSH restrito**

```bash
PORTAS_TCP="80, 443"
SSH_ORIGENS="203.0.113.5"
```

**Servidor WireGuard**

```bash
PORTAS_UDP="51820"
```

**Roteador com redirecionamento**

```bash
ROTEADOR="sim"
WAN="enp1s0"
LAN="enp2s0"
REDIRECIONAR="8080:192.168.1.10:80"
```

O script não instala servidor DHCP nem DNS; ele apenas libera essas portas para a rede local.

## Como funciona

As regras ficam em uma tabela própria, `inet meu_firewall`, sem apagar as demais. O tráfego de entrada é avaliado nesta ordem:

1. Interface local e IPs confiáveis são aceitos.
2. IPs bloqueados ou banidos são descartados.
3. Conexões já estabelecidas são aceitas.
4. Pacotes inválidos e excesso de ping são descartados.
5. ICMP, SSH e portas abertas são aceitos.
6. Portas armadilha banem a origem.
7. Todo o resto é registrado (com limite) e descartado.

| Caminho | Conteúdo |
|---|---|
| `/etc/meu-firewall.conf` | Configuração |
| `/etc/meu-firewall.bloqueados` | Lista de bloqueio |
| `/usr/local/sbin/meu-firewall` | Cópia do script usada no boot |
| `/etc/systemd/system/meu-firewall.service` | Serviço do systemd |

Após atualizar o script, rode `instalar` novamente para atualizar a cópia do boot.

## Solução de problemas

**Perdi o acesso por SSH.** Durante o teste, espere 60 segundos. Depois de confirmado, use o console físico ou do provedor:

```bash
sudo bash firewall-pro.sh desligar
```

**Um serviço não responde.** Verifique se a porta está em `PORTAS_TCP` ou `PORTAS_UDP` e consulte `logs`.

**Meu IP foi banido.** Use `desbloquear SEU_IP` e adicione-o a `CONFIAVEIS`.

**Atualizações ou sites pararam de funcionar.** Se `SAIDA_RESTRITA="sim"`, confira as portas de saída.

## Desinstalação

```bash
sudo bash firewall-pro.sh desinstalar --tudo
```

## Limitações

- Não inspeciona o conteúdo do tráfego e não substitui atualizações, senhas fortes ou autenticação SSH por chave.
- IPs de origem podem ser falsificados, o que permite provocar o banimento de um endereço legítimo. Para desativar, use `ARMADILHAS=""`.
- Portas publicadas pelo Docker não passam pelas regras de entrada.
- O modo roteador pode afetar Docker e máquinas virtuais.
- O `testes.sh` cobre o filtro IPv4; NAT, IPv6 e ativação no boot ainda precisam de validação.
- Executar `nft -f` manualmente com `flush ruleset` apaga as regras até o próximo `instalar`.

## Contribuindo

Abra uma *issue* descrevendo o problema ou envie um *pull request*. Antes, verifique a sintaxe com `bash -n arquivo.sh` e rode `sudo bash testes.sh`.

## Licença

MIT. Veja o arquivo `LICENSE`.
