# Threat Model — Firewall Pro

## Purpose and security boundary

Firewall Pro is a local Linux firewall policy manager. It generates and applies nftables rules in the dedicated table inet firewall_pro.

Its security boundary is the host network stack. The project is not a network detection system, endpoint protection suite, application firewall, or remote fleet-management platform.

## Assets to protect

- Availability of the host and remote administrative access.
- Inbound network services exposed by the host.
- Integrity of the Firewall Pro policy and persistent block list.
- Host forwarding behavior and the sysctl values changed by router mode.
- Administrative visibility into dropped traffic and active rules.

## Trust assumptions

- The host kernel, nftables, systemd, and root account are trusted.
- The administrator has console or provider-level recovery access before applying a new remote policy.
- Configuration and state directories are writable only by root.
- The host is not already controlled by another firewall manager with a conflicting policy.
- Kernel and nftables versions provide the features used by the selected configuration.

A compromised root account or kernel is outside this tool's protection boundary.

## Main attack surfaces

### Configuration files

A root-owned configuration file must not become executable code. The parser accepts only known keys and quoted scalar values. It does not use shell source or eval.

Values are restricted before being interpolated into nftables syntax. The complete generated ruleset is then checked with nftables check-only mode before it is applied.

The candidate configuration and last confirmed configuration are kept separately. A rejected test must not silently become the policy loaded on the next boot.

### Network policy changes

A bad firewall update can terminate remote access. Test mode snapshots the active table and selected network sysctls, schedules a transient systemd rollback timer, then applies the candidate policy.

The administrator must confirm within 60 seconds. If the session disappears or the deadline expires, the timer runs the rollback command independently of the original terminal process.

The last confirmed configuration is promoted only after confirmation.

### Address and port inputs

Ports, interface names, forwarding expressions, address lists, and profile names are constrained before use. nftables performs the final syntax and type validation.

Permanent blocks are evaluated before trusted-address accept rules. An address present in both lists remains blocked.

### nftables ownership

Firewall Pro creates and replaces only its own table. It does not call flush ruleset and does not delete unrelated tables.

The table name is reserved for this application. Administrators should not create unrelated rules inside inet firewall_pro.

## Security controls

- Default-drop input chain.
- Dedicated nftables table.
- nftables check-only validation before application.
- Atomic batch replacement of the managed table.
- 60-second test confirmation with systemd rollback timer.
- Snapshot and restoration of the prior managed table.
- Snapshot and restoration of selected forwarding sysctls.
- Non-executable configuration parser.
- Strict key allow-list and constrained input values.
- Persistent IPv4 and IPv6 block lists.
- Deny-before-allow precedence.
- Per-source SSH new-connection rate meters.
- Temporary bans for configured TCP trap ports.
- Bounded/rate-limited kernel logging.
- Static syntax checks and unit tests in CI.
- Isolated network namespace integration tests.

## Explicit non-goals

Firewall Pro does not currently:

- Inspect application payloads or perform deep packet inspection.
- Detect failed SSH password or key authentication attempts.
- Parse sshd authentication logs or replace tools such as fail2ban.
- Provide threat-intelligence feeds or reputation scoring.
- Protect a compromised host, root account, kernel, or privileged container.
- Guarantee control over Docker-published traffic that traverses forwarding/NAT paths.
- Provide a remote cloud control plane or telemetry service.
- Replace application authentication, patching, SSH keys, MFA, backups, or host hardening.

The SSH meter limits new TCP connections per source address. It is not an authentication-failure detector. Trap-port bans are triggered by new TCP connections to configured trap ports.

## Operational risks and mitigations

| Risk | Mitigation / operator action |
|---|---|
| Remote administrator is locked out | Use test mode, a second SSH session, and console/provider recovery access |
| UFW/firewalld rules conflict | Installer refuses while either service is active; choose one manager |
| Docker or virtualization traffic is affected | Do not enable router mode on a container/VM host without a dedicated forwarding test |
| Output restriction breaks updates or VPN | Keep disabled unless the required egress policy has been mapped |
| Trusted range is too broad | Keep TRUSTED minimal; trusted sources receive broad input access |
| Trap ports cause false bans | Disable TRAP_PORTS or tune the list for the host's real services |
| Kernel lacks a required nft feature | Validate on the target kernel with integration tests before deployment |
| Power loss occurs during a trial | Unconfirmed policy is not promoted; on reboot the service loads the last confirmed configuration |

## Release gate

A release must not be described as production-ready until:

1. Unit tests and shell static checks pass.
2. IPv4 and IPv6 namespace integration tests pass on the declared support matrix.
3. NAT and port-forward tests cover both address families documented as supported.
4. Rollback is exercised for timeout, rejection, application failure, and interrupted sessions.
5. Upgrade, disable, uninstall, and boot restoration are tested on supported distributions.
6. Compatibility limitations for Docker, UFW, firewalld, VPNs, and virtualization are documented.
7. The generated policy and privilege boundary receive an independent review.

Until those checks are complete, use the project as a development/testing tool and keep an out-of-band recovery path available.
