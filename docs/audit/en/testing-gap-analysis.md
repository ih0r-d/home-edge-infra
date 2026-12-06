# Testing gap analysis

[Audit index](README.md) · [Українська](../uk/testing-gap-analysis.md)

No committed test suite, test fixtures, CI execution or recovery exercise was found. Static parse/lint validates source shape and some module conventions. It does not exercise rendered templates, conditional branches, shell expansion, startup, clean provisioning or repeated execution. The first test should assert that the intended deploy is actually reachable and that a supported app responds.

| Layer | Missing checks and acceptance |
| --- | --- |
| Unit | Validate unknown/duplicate/type/value/CIDR errors, schema merge/migrations, credential generation and atomic state recovery with fake secrets, deterministic env output and eligibility decisions. |
| Render | Render each representative option set, parse systemd, SSH, Samba and Compose, verify no secret disclosure, compare paths and effective ports across layers. |
| Ubuntu integration | First/bootstrap twice, failed/interrupted steps, tags and check mode on fresh and existing system, package versions and actual unit graphs, enabled/disabled transition, engine socket and service restart. |
| Security | ACL matrix for LAN, tailnet, IPv6 and loopback, key-only SSH and rescue, Docker forward policy, permissions, secret handling and image artifact verification. |
| Storage and backup | Missing/wrong/moved/late SSD, nested mounts, no microSD application writes, failure on insufficient space, off-device backup, restore transactional datasets and recover SSH after boot failure. |
| Application and updates | Isolated Compose/native apps, no unrelated deletion, read/write identity, worker starvation and budgets, failed health/rollback, safe database migrations and offline restart after images cached. |
| Pi system | Ubuntu Noble actual ARM64 hardware boot, SSD and USB behavior, thermals/power, CGNAT and tailnet operation, known-good release recovery under documented RPO/RTO. |

Run unit and static checks before isolated Linux integration. Treat hardware and restore exercises as release gates. Compare stat, mounts, enabled units and application data before and after the second run; a zero changed counter alone is insufficient.

[just/validation.just:17-56](../../../just/validation.just#L17-L56) · [.github/workflows/validate.yaml](../../../.github/workflows/validate.yaml) · [.github/workflows/release.yaml](../../../.github/workflows/release.yaml) · [ansible/playbooks/tasks/deployment-preflight.yaml:10-65](../../../ansible/playbooks/tasks/deployment-preflight.yaml#L10-L65) · [ansible/roles/services_deploy/tasks/reconcile.yaml:2-20](../../../ansible/roles/services_deploy/tasks/reconcile.yaml#L2-L20)
