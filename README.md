# Firewall Pro

**Gerenciador local de firewall para Linux, construído sobre nftables.**

O Firewall Pro transforma políticas de rede em uma configuração declarativa, validada antes da aplicação, com regras isoladas em uma tabela própria, CLI, TUI, perfis, monitoramento e rollback temporizado para alterações remotas.

> **Estado do projeto:** desenvolvimento ativo (0.2.0-dev). Ainda não é uma versão estável nem foi submetido a auditoria de segurança independente. Valide os cenários da sua distribuição e topologia antes de utilizá-lo em sistemas importantes.

## Objetivos

- Aplicar política de entrada com bloqueio por padrão.
- Preservar as regras de outros componentes, sem executar flush ruleset.
- Validar o conjunto completo de regras antes de substituir a política ativa.
- Permitir testar mudanças com restauração automática após 60 segundos sem confirmação.
- Manter a configuração editável separada da última configuração confirmada.
- Oferecer proteção básica por origem, bloqueios permanentes e banimentos temporários.
- Administrar IPv4, IPv6 e, opcionalmente, encaminhamento/NAT.
- Fornecer testes reproduzíveis com network namespaces.

## Arquitetura

| Módulo | Responsabilidade |
|---|---|
| 01. Firewall Core | Geração de regras, validação, aplicação atômica e rollback |
| 02. Configuration & Policy | Parser seguro, perfis, listas de permissão e bloqueio |
| 03. Security Protection | Limitação de novas conexões SSH e banimentos temporários |
| 04. Network Management | IPv4, IPv6, encaminhamento, NAT e port forwarding |
| 05. Testing & QA | Testes unitários, testes de rede isolada e CI |
| 06. CLI & TUI | Interface administrativa e comandos operacionais |
| 07. Monitoring & Audit | Estado, contadores, eventos e diagnóstico |
| 08. Packaging & Release | Instalação, systemd, desinstalação e documentação |

### Estrutura do repositório

```text
.
├── bin/
│   └── firewall-pro
├── lib/
│   ├── common.sh
│   ├── config.sh
│   ├── policy.sh
│   ├── protection.sh
│   ├── network.sh
│   ├── ruleset.sh
│   ├── state.sh
│   ├── testing.sh
│   ├── audit.sh
│   ├── tui.sh
│   └── installer.sh
├── tests/
│   ├── unit.sh
│   └── integration.sh
├── docs/
│   ├── ROADMAP.md
│   └── THREAT_MODEL.md
├── .github/workflows/
│   └── ci.yml
├── firewall-pro.sh
└── firewall-menu.sh
```

Os arquivos firewall-pro.sh e firewall-menu.sh são pontos de entrada compatíveis com o fluxo anterior. O motor e as funcionalidades ficam nos módulos em lib/.

## Requisitos

- Linux com suporte a nftables.
- Bash 5 ou compatível com os recursos utilizados.
- nftables (nft).
- systemd e systemd-run para instalação e rollback temporizado.
- iproute2 e Python 3 para os testes de integração.
- whiptail para a interface TUI.
- Acesso root para operações no firewall.

O modo NAT em uma família inet requer suporte do kernel para NAT em tabelas inet (kernel 5.2 ou posterior).

### Instalação das dependências

Debian/Ubuntu:

```bash
sudo apt update
sudo apt install nftables iproute2 python3 whiptail
```

Fedora:

```bash
sudo dnf install nftables iproute iproute-tc python3 newt
```

## Instalação

Clone o projeto:

```bash
git clone https://github.com/eu-waliston/Firewall_Pro.git
cd Firewall_Pro
```

Antes de instalar, confira se ufw ou firewalld está ativo. O instalador se recusa a prosseguir nesses casos e não desativa outro gerenciador automaticamente. Escolha conscientemente qual ferramenta será responsável pela política do host.

**Migração da versão anterior:** o instalador também verifica o serviço legado `meu-firewall.service` e a tabela `inet meu_firewall`. Se encontrar qualquer um deles ativo/habilitado, interrompe a instalação para evitar dois motores de firewall no mesmo host. Desative a versão antiga manualmente, depois de garantir acesso ao console do provedor. Quando os arquivos novos ainda não existem, o instalador copia `/etc/meu-firewall.conf` e `/etc/meu-firewall.bloqueados` para os novos caminhos; a configuração é normalizada ao ser salva.

Em uma sessão SSH, abra uma segunda conexão antes de aplicar a política.

```bash
sudo bash firewall-pro.sh install
```

O instalador copia os módulos para /usr/local/lib/firewall-pro, instala a CLI em /usr/local/sbin/firewall-pro e prepara firewall-pro.service.

A política é aplicada em modo de teste. Em até 60 segundos, confirme digitando:

```text
CONFIRMAR
```

Sem confirmação, o timer do systemd restaura a tabela nftables anterior e os parâmetros de rede capturados antes do teste. O timer continua funcionando mesmo se a sessão do terminal ou SSH for encerrada.

O serviço é habilitado no boot somente depois da confirmação.

## Uso

Ajuda:

```bash
sudo firewall-pro help
```

Quando ainda estiver no diretório do projeto, use o wrapper:

```bash
sudo bash firewall-pro.sh help
```

| Comando | Descrição |
|---|---|
| test | Aplica a configuração candidata e exige confirmação em 60 segundos |
| apply | Aplica a última política confirmada; usado pelo systemd |
| rollback | Restaura o snapshot pendente |
| status | Exibe estado, serviço, parâmetros de encaminhamento e regras |
| disable | Remove somente a tabela do Firewall Pro e restaura sysctls salvos |
| configure | Edita o arquivo de configuração candidata |
| config | Exibe a configuração candidata |
| block IP/CIDR | Adiciona bloqueio permanente e testa a alteração |
| unblock IP/CIDR | Remove bloqueio permanente e testa a alteração |
| blocked | Lista bloqueios persistentes |
| profile save NOME | Salva a configuração candidata como perfil |
| profile list | Lista perfis |
| profile apply NOME | Copia um perfil para a configuração candidata |
| counters | Exibe regras e contadores do nftables |
| events [N] | Exibe os últimos eventos de segurança do kernel |
| follow | Acompanha eventos em tempo real |
| diagnose | Exibe dados de diagnóstico |
| tui | Abre a interface interativa |
| validate | Executa verificações estáticas e testes unitários |
| test-integration | Executa testes com namespaces de rede |
| install | Instala e habilita o serviço |
| uninstall | Remove os binários e preserva configurações |
| uninstall --purge | Remove também configuração e estado local |

### Interface TUI

```bash
sudo bash firewall-menu.sh
```

Ou:

```bash
sudo firewall-pro tui
```

## Segurança das alterações

O arquivo editável e a última política confirmada são armazenados separadamente:

- Candidata: /etc/firewall-pro/firewall.conf
- Confirmada: /var/lib/firewall-pro/firewall.active.conf
- Bloqueios permanentes: /etc/firewall-pro/blocked.list
- Estado e perfis: /var/lib/firewall-pro/
- Snapshot temporário: /run/firewall-pro/rollback/

O parser não executa o arquivo de configuração como código shell. Ele aceita somente pares CHAVE="valor", rejeita chaves desconhecidas e valida valores antes de gerar a política nftables.

As configurações legadas em português (por exemplo, PORTAS_TCP, CONFIAVEIS, ROTEADOR) são reconhecidas para facilitar a migração. Na próxima gravação, o arquivo é normalizado para as chaves atuais em inglês.

### Fluxo de teste

1. A configuração é validada.
2. O estado atual da tabela e os sysctls relevantes são registrados.
3. O conjunto de regras é validado com nft -c.
4. Um timer transient do systemd agenda o rollback.
5. As regras e os parâmetros de rede são aplicados.
6. O operador confirma em até 60 segundos.
7. Se a confirmação não ocorrer, o snapshot anterior é restaurado.

A política só é promovida para firewall.active.conf depois da confirmação.

## Configuração

Edite:

```bash
sudo nano /etc/firewall-pro/firewall.conf
```

Exemplo:

```ini
SSH_PORT=""
SSH_SOURCES=""
TCP_PORTS="80,443"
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
```

Depois de editar, teste:

```bash
sudo firewall-pro test
```

Não use apply para testar alterações manuais: apply é o caminho não interativo usado para restaurar a última configuração confirmada no boot e pelo systemd.

### Principais opções

| Opção | Descrição |
|---|---|
| SSH_PORT | Porta SSH. Vazio tenta detectar com sshd -T e usa 22 como fallback; nao não libera SSH |
| SSH_SOURCES | Endereços/redes autorizados a abrir SSH; vazio permite qualquer origem sujeita ao limite. Quando definido, a restrição prevalece mesmo que a porta também apareça em TCP_PORTS |
| TCP_PORTS | Portas TCP de entrada |
| UDP_PORTS | Portas UDP de entrada |
| TRUSTED | Origens com acesso total à cadeia de entrada |
| TRAP_PORTS | Portas TCP que geram banimento temporário |
| BAN_DURATION | Duração do banimento, por exemplo 30m ou 1h |
| ENABLE_ANTISPOOF | Ativa validação de rota de origem via fib |
| RESTRICT_OUTPUT | Ativa política restritiva para tráfego de saída |
| OUTPUT_TCP / OUTPUT_UDP | Portas TCP/UDP permitidas na saída restrita |
| ROUTER | Ativa encaminhamento IPv4, filtro de forward e NAT |
| WAN_INTERFACE / LAN_INTERFACE | Interfaces WAN e LAN |
| ROUTER_IPV6 | Ativa encaminhamento IPv6 e masquerade IPv6 no modo roteador |
| PORT_FORWARD | Regras de redirecionamento no formato porta_externa:destino:porta_interna[/tcp|/udp] |

Listas aceitam itens separados por vírgula e intervalos de portas, por exemplo 8000-8010.

Exemplo de redirecionamento:

```ini
ROUTER="sim"
WAN_INTERFACE="enp1s0"
LAN_INTERFACE="enp2s0"
PORT_FORWARD="8080:192.168.1.10:80/tcp 51820:192.168.1.20:51820/udp"
```

Para destino IPv6, coloque o endereço entre colchetes:

```ini
PORT_FORWARD="8443:[fd00::10]:443/tcp"
```

O modo roteador não instala DHCP nem DNS. Ele só aplica as políticas de encaminhamento/NAT.

## Proteções incluídas

- Política de entrada drop por padrão.
- Bloqueios IPv4 e IPv6 persistentes, aplicados também ao tráfego encaminhado no modo roteador.
- Banimentos temporários por tentativas TCP nas portas armadilha, também consultados na cadeia de encaminhamento.
- Rate limiting de novas conexões SSH por endereço de origem usando meters nftables.
- Regras explícitas para tráfego estabelecido e relacionado.
- Tratamento básico de pacotes inválidos e ICMP/ICMPv6.
- Registro limitado de pacotes descartados.
- Política opcional de saída restrita.
- Encaminhamento e NAT opcionais; IPv6 encaminhado é descartado por padrão no modo roteador até que ROUTER_IPV6 seja explicitamente habilitado.
- Anti-spoofing opcional com validação FIB nas cadeias de entrada e encaminhamento.

**Limite importante:** o limitador SSH observa novas conexões TCP por IP. Ele não lê logs de autenticação do sshd, não identifica senhas erradas e não é um detector de brute force baseado em falhas de login. Os banimentos automáticos atuais são disparados pelas portas armadilha, não por falhas de autenticação SSH.

## Testes e qualidade

Testes unitários (sem modificar o firewall do host):

```bash
bash tests/unit.sh
```

Verificação estática:

```bash
bash bin/firewall-pro validate
```

Testes de integração IPv4/IPv6 com tráfego real em network namespaces isolados:

```bash
sudo bash tests/integration.sh
```

A suíte de integração cria namespaces fwpro-srv e fwpro-cli, aplica a política dentro do namespace do servidor, testa portas liberadas e bloqueadas e verifica que a lista de bloqueio prevalece sobre a lista de confiança. Ela exige iproute2, nftables, Python 3 e permissões de rede no kernel.

## Monitoramento e auditoria

```bash
sudo firewall-pro status
sudo firewall-pro counters
sudo firewall-pro events 100
sudo firewall-pro follow
sudo firewall-pro diagnose
```

Os eventos são registrados no kernel com o prefixo FWPRO e consultados pelo journal. Os contadores são os próprios contadores nftables das regras.

## Compatibilidade e limitações

- O Firewall Pro gerencia sua própria tabela inet firewall_pro; não executa flush ruleset.
- Não use simultaneamente como firewall principal com UFW ou firewalld. O instalador verifica esses serviços e se recusa a instalar quando estão ativos.
- A versão anterior usava o serviço meu-firewall.service e a tabela inet meu_firewall. O instalador detecta ambos e exige que a versão antiga seja desativada manualmente antes da migração; ele pode importar os arquivos antigos de configuração e bloqueios se os novos ainda não existirem.
- Portas publicadas pelo Docker podem seguir o caminho de encaminhamento (FORWARD) e não a cadeia INPUT. O modo roteador também aplica uma política própria de forward e pode interferir com Docker, VPNs e máquinas virtuais.
- RESTRICT_OUTPUT="sim" pode impedir atualizações, NTP, VPNs, serviços internos ou qualquer saída que não esteja liberada.
- O modo roteador altera sysctls de encaminhamento. Os valores originais são salvos para permitir restauração.
- Regras de filtragem não inspecionam o conteúdo de aplicações e não substituem atualização do sistema, SSH por chave, MFA ou controles em cada serviço.
- O suporte depende da versão do kernel, nftables e dos recursos de NAT disponíveis na distribuição.

Consulte docs/THREAT_MODEL.md e docs/ROADMAP.md antes de avaliar implantação.

## Desinstalação

```bash
sudo firewall-pro uninstall
```

Para remover também configuração e estado:

```bash
sudo firewall-pro uninstall --purge
```

## Licença

MIT. Consulte LICENSE.
