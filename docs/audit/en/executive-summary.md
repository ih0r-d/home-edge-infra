# Executive summary

[Audit index](README.md) · [Українська](../uk/executive-summary.md)

The repository has a useful local Ubuntu/ARM64 foundation. Base, UUID-backed storage, Docker, Tailscale, Samba and Cockpit are implemented as reachable role code. Backup and configuration validation are partial. The normal deploy only prepares the smart-home stack. No application containers are reconciled by the entry point, and installer/update/doctor/release/validation workflow placeholders are empty. Target runtime is **UNVERIFIED**. The audit found no confirmed CRITICAL-severity issue. DEP-01 is a confirmed HIGH blocker to the named deploy outcome, and backup recovery, storage boundaries and release readiness block production adoption.

Preserve the modular Ansible base, mount guards, Docker/Compose, SSH/Tailscale, Just and encrypted Restic design. Improve key-only management and scope ingress and firewall revocation. Retire HA, Zigbee and remaining camera assumptions after verified archival. Make Samba, Cockpit and Mosquitto optional. Home Assistant's versioned source image still includes go2rtc 1.9.15 from AlexxIT; AdGuard and NGINX historical Russian origin requires separate interpretation from current control and actual installed scope. Mosquitto 2.0.22 is in an upstream advisory range with deployment-specific applicability. [Security](security-audit.md) · [Provenance](supply-chain-audit.md)

A minimal single-node direction uses native systemd and trusted Compose, local SSD data, operator-owned app workspaces with independent release boundaries and off-device verified backups. Fix SSD and remote access, define scoped lifecycle semantics, and test two independent applications before adding additional brokers or observability. Source syntax, task listings, current YAML/config, offline Ansible lint and Compose models passed. Active Pi checks, artifact SBOM and restores remain open. [Validation](validation-report.md) · [Roadmap](recommended-roadmap.md)

| Dimension | Rating / 10 | Basis |
| --- | --- | --- |
| Architecture | 5 | Useful layer split and SSD runtime, tied to smart-home lifecycle. |
| Security | 4 | Defensive controls coexist with password default, incomplete revocation and shared engine trust. |
| Maintainability | 5 | Small modular tasks and roles, but conflicting owners and obsolete coupling. |
| Reliability | 4 | UUID guards and local checks coexist with incomplete recovery and unverified runtime. |
| Configuration | 4 | Modular defaults and duplicate detection, no enforced merged schema. |
| Developer experience | 5 | Useful grouped Just recipes and uv lock, bootstrapping and diagnostics unfinished. |
| Test coverage | 1 | Static checks only, no committed automated test suite. |
| Operational readiness | 3 | No verified installation, rollback, release, or disaster recovery. |
| Edge platform suitability | 5 | Good substrate potential, no independent app ownership or budgets yet. |
| Documentation completeness | 1 | Existing tracked docs and root README are mostly empty; this audit excluded from rating. |
