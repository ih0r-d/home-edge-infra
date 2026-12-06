# Developer experience audit

[Audit index](README.md) · [Українська](../uk/developer-experience-audit.md)

## Operator workflow

| Domain | Existing recipes and behavior |
| --- | --- |
| Setup / infrastructure | `dependencies` syncs uv and installs Galaxy. `bootstrap` and `deploy` require Linux then prompt sudo through Ansible. `deploy-tasks` and `tasks` filter formatted task lists through awk; raw task listing is useful for evidence. |
| Validation | `inventory`, `check`, `lint-yaml`, `lint-ansible`, `config-check`, `validate`. The aggregate chains static commands without Compose checks. `format-yaml`, `format-ansible`, `fix-ansible`, `format` and `fix` can write files. |
| Network / storage / admin | `tailscale-login/status/ip`, `samba-password/status/connections/check`, `cockpit-status/logs/listen`. Several operational recipes depend on systemctl or privilege but have no explicit Linux/environment gate. |
| Backup | `backup-run/status/schedule/logs`. No initialization, restore, retention or repository verification workflow in Just. `backup-run` starts the systemd oneshot. |
| Services | `services-check/list/status/logs/follow/restart/stats`. Project directory resolves to checkout. Most commands depend on current Docker context and access. Lack of uniform profile/environment treatment can change effective service selection. |
| Legacy smart home | HA status, logs/follow, restart, in-container config check and version. MQTT status, logs/follow, restart, metrics. Zigbee status, logs/follow, restart, device listing. Management assumes runtime and correct credentials. |

Commands are discoverable by group and use concise output. Some take quoted parameters through `quote()`, some interpolate raw line counts/users/tag selectors inside double quotes. This is a local privileged-command hygiene risk if passed untrusted values. Use safe argument construction and consistently preserve stderr and exit codes. The controller pins Python 3.13 and uses local `/usr/bin/python3` for modules, so Ubuntu system Python and controller Python are separate. uv can resolve or install tools and dependencies as a side effect of `uv run --locked`. Docker permissions differ between sudo-run Ansible and current-user Just. macOS supports static tooling and Compose parsing and is excluded by the infrastructure recipes from provisioning. Neither a laptop nor Docker Desktop needs to be a production management dependency.

Choose a versioned Pi-local installation with a single documented operator workflow via SSH. Preflight available tools separately from install. Keep Just as a thin interface around standard tools. Group check, status, logs, update and recovery consistently, surface meaningful messages, and design a read-only redacted doctor. Provide an independent app directory/runbook so apps need no core Git changes. [Validation](validation-report.md) · [Lifecycle gaps](implementation-status.md)

[justfile:2-31](../../../justfile#L2-L31) · [just/setup.just:4-12](../../../just/setup.just#L4-L12) · [just/infrastructure.just:4-17](../../../just/infrastructure.just#L4-L17) · [just/validation.just:1-95](../../../just/validation.just#L1-L95) · [just/deployment.just:2-8](../../../just/deployment.just#L2-L8) · [just/services.just:1-56](../../../just/services.just#L1-L56) · [install.sh](../../../install.sh) · [scripts/update.sh](../../../scripts/update.sh) · [scripts/doctor.sh](../../../scripts/doctor.sh) · [README.md](../../../README.md)
