# Firewall Pro — Roadmap

Firewall Pro is evolving from a collection of Bash scripts into a reliable Linux
firewall management tool built on top of nftables.

The priority is correctness and recoverability. New features must not weaken
the safety of the firewall engine.

## Product principles

1. **Fail safely:** invalid configuration must never replace the active ruleset.
2. **Apply atomically:** validate a complete ruleset before changing the live one.
3. **Rollback reliably:** restore both firewall rules and kernel settings when
   confirmation fails or an operation is interrupted.
4. **Respect the host:** never flush the global nftables ruleset or silently
   overwrite rules owned by other tools.
5. **Make state explicit:** distinguish edited, tested, active, and boot-persistent
   configuration.
6. **Test real behavior:** verify packet filtering in isolated network namespaces,
   not only command exit codes.
7. **Document limitations:** do not describe a feature as supported until its
   behavior is covered by tests.

## Milestones

### 0.2 — Core hardening

- Make ruleset replacement safe on first run and on repeated runs.
- Ensure permanent blocks take precedence over trusted-address allow rules.
- Make SSH rate limiting and temporary bans effective and observable.
- Make test mode restore the previous ruleset after rejection, timeout, signal,
  or application failure.
- Restore kernel forwarding settings when router mode is disabled or removed.
- Validate configuration values before generating nftables syntax.
- Make install, upgrade, disable, and uninstall operations idempotent.
- Fix README commands, filenames, project naming, and license attribution.

### 0.3 — Test coverage

- Expand namespace-based tests for IPv4 and IPv6.
- Cover SSH rate limiting, temporary bans, permanent blocks, and allow-list
  precedence.
- Test rollback paths, including failed application and interrupted sessions.
- Test router/NAT behavior in isolated topologies.
- Run syntax checks and ShellCheck in GitHub Actions.

### 0.4 — Operator experience

- Stabilize the command-line interface and exit codes.
- Improve TUI validation and make unsaved changes explicit.
- Add structured status output suitable for scripts.
- Add safe diagnostics for active rules, service state, and recent events.

### 0.5 — Visibility and policy management

- Add event counters and useful log summaries.
- Introduce named policy profiles with validation and import/export.
- Add configuration backups and change history.
- Keep monitoring local by default; no telemetry without explicit opt-in.

### 1.0 — Stable release

- Publish supported distributions and kernel requirements.
- Provide installation and upgrade packages.
- Document threat model, operational limitations, recovery procedures, and
  compatibility with UFW, firewalld, Docker, and virtualization.
- Require automated tests to pass before release.

## Out of scope for the first stabilization cycle

- A remote cloud control plane.
- Automatic public-IP reputation feeds.
- Deep packet inspection or claims of being an IDS/IPS.
- A web dashboard before the firewall engine and local APIs are stable.

## Definition of done

A milestone is complete only when its behavior is documented, covered by an
automated test where practical, and safe to use repeatedly. A successful
\`nft -f\` invocation alone is not proof that the resulting firewall policy is
correct.
