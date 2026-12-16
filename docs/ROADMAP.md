# Firewall Pro — Roadmap

The project is evolving from a small collection of Bash scripts into a reliable local Linux firewall manager built on nftables.

The priority is correctness and recoverability. New features must not weaken the safety of the firewall engine.

## Product principles

1. **Fail safely:** invalid configuration must never replace the active ruleset.
2. **Apply atomically:** validate a complete ruleset before changing the live one.
3. **Rollback reliably:** restore firewall rules and relevant kernel settings after rejection, timeout, or interrupted sessions.
4. **Respect the host:** never flush the global nftables ruleset or silently overwrite another manager's rules.
5. **Make state explicit:** distinguish candidate, tested, active, and boot-persistent configuration.
6. **Test real behavior:** verify packet filtering in isolated network namespaces, not only command exit codes.
7. **Document limitations:** do not describe a feature as supported until its behavior is covered by tests.

## Eight development modules

### 01 — Firewall Core
- Dedicated nftables table and ruleset generation.
- Check-only validation and atomic managed-table replacement.
- Snapshot, transient systemd rollback timer, and restoration.
- Separate candidate and last-confirmed configuration.

### 02 — Configuration & Policy Engine
- Non-executable allow-listed configuration parser.
- Validation of ports, interfaces, address expressions, and forwarding entries.
- Legacy Portuguese key mapping.
- Persistent block list and named configuration profiles.

### 03 — Security Protection
- Default-drop inbound policy.
- Per-source SSH new-connection rate meters.
- Temporary bans for configured TCP trap ports.
- Explicit distinction between connection-rate protection and authentication-failure detection.

### 04 — Network Management
- IPv4 and IPv6 filtering.
- Optional forwarding and NAT.
- Port forwarding and sysctl state capture/restoration.
- Compatibility notes for Docker, VPNs, and virtualization.

### 05 — Testing & Quality Assurance
- Unit tests for parser, policy ordering, and input validation.
- Namespace integration tests for IPv4, IPv6, allowed/blocked ports, and deny precedence.
- Bash syntax and ShellCheck CI.
- Further rollback/NAT failure tests required before a stable release.

### 06 — CLI & TUI
- Unified command-line entry point.
- Whiptail-based local interface.
- Profile, block-list, status, and diagnostics commands.
- Stable exit codes and structured output remain future hardening work.

### 07 — Monitoring & Audit
- Active policy status.
- nftables counters.
- Kernel event log queries and follow mode.
- Detailed historical audit records remain future work.

### 08 — Packaging & Release
- Local installation and systemd integration.
- Upgrade and uninstall flows.
- Configuration preservation and optional purge.
- Threat model, configuration reference, and release gate.

## Next validation work

The current development branch establishes the component boundaries and initial automated tests. Before a 1.0 release, extend tests to cover:

- SSH meter behavior and temporary ban expiry.
- NAT and IPv4/IPv6 port forwarding.
- Failed sysctl changes and rollback after partial application.
- Signal/session interruption and timer execution.
- Upgrades from the original repository layout.
- Boot, disable, uninstall, and reinstall on supported distributions.
- Compatibility with Docker, VPNs, and virtualization.

## Out of scope before 1.0

- Remote cloud control plane.
- Automatic public IP reputation feeds.
- Deep packet inspection or IDS/IPS claims.
- Web dashboard before the local engine and operational API are stable.

## Definition of done

A module is complete only when its behavior is documented, its relevant tests pass, and known limitations are explicit. A successful nftables command alone is not proof that the resulting firewall policy is correct.
