# Validation report

[Audit index](README.md) · [Українська](../uk/validation-report.md)

Checks ran from Darwin arm64, Python 3.13.3 and the repository venv (ansible-core 2.21.7), with Docker Compose v2.40.3-desktop.1. Most used an isolated copy of readable Git-visible files. All Ansible scratch and XDG caches were redirected to that copy. `<repo>`, `<snapshot>` and `<home>` denote original checkout, temporary copy and home. Logs below and in YAML preserve warnings/errors after local paths are normalized. The first Ansible version/lint tool-discovery probe using the default cache hit a sandbox permission error for `~/.ansible/tmp`. The documented version command then succeeded with temporary paths. The linter initially failed because offline mode defaults to `~/.ansible`, and passed after setting ANSIBLE_HOME to a scratch directory and explicitly using already-installed collections. No dependency synchronization, target service commands or play execution occurred.

| Check | Command | Directory | Exit | Result |
| --- | --- | --- | --- | --- |
| git-worktree | `git --no-optional-locks diff --check` | `<repo>` | 0 | PASS |
| git-index | `git --no-optional-locks diff --cached --check` | `<repo>` | 0 | PASS |
| just-list | `just --list` | `<repo>` | 0 | PASS |
| just-format | `just --unstable --fmt --check` | `<snapshot>` | 0 | PASS |
| config | `<repo>/.venv/bin/python -B scripts/validate-config.py` | `<snapshot>` | 0 | PASS |
| yaml | `<repo>/.venv/bin/yamllint .` | `<snapshot>` | 0 | PASS |
| ansible-version | `<repo>/.venv/bin/ansible-playbook --version` | `<snapshot>/ansible` | 0 | PASS |
| bootstrap-syntax-check | `<repo>/.venv/bin/ansible-playbook playbooks/bootstrap.yaml --syntax-check` | `<snapshot>/ansible` | 0 | PASS |
| bootstrap-list-tasks | `<repo>/.venv/bin/ansible-playbook playbooks/bootstrap.yaml --list-tasks` | `<snapshot>/ansible` | 0 | PASS |
| deploy-syntax-check | `<repo>/.venv/bin/ansible-playbook playbooks/deploy.yaml --syntax-check` | `<snapshot>/ansible` | 0 | PASS |
| deploy-list-tasks | `<repo>/.venv/bin/ansible-playbook playbooks/deploy.yaml --list-tasks` | `<snapshot>/ansible` | 0 | PASS |
| inventory | `<repo>/.venv/bin/ansible-inventory --graph` | `<snapshot>/ansible` | 0 | PASS |
| ansible-lint | `<repo>/.venv/bin/ansible-lint --offline -c ../.ansible-lint` | `<snapshot>/ansible` | 1 | FAILED_ENVIRONMENT |
| compose-version | `docker compose --project-directory services --file services/docker-compose.yaml version` | `<snapshot>` | 0 | PASS |
| compose-base | `docker compose --project-directory services --file services/docker-compose.yaml config --quiet` | `<snapshot>` | 0 | PASS |
| compose-all | `docker compose --project-directory services --file services/docker-compose.yaml --profile '*' config --quiet` | `<snapshot>` | 0 | PASS |
| compose-services | `docker compose --project-directory services --file services/docker-compose.yaml --profile '*' config --services` | `<snapshot>` | 0 | PASS |
| ansible-lint-offline | `<repo>/.venv/bin/ansible-lint --offline -c ../.ansible-lint` | `<snapshot>/ansible` | 0 | PASS |
| deploy-role-integration | `rg -n services_deploy playbooks` | `<snapshot>/ansible` | 1 | NO_MATCH_EXPECTED |
| git-secret-path-history | `git log --all --format=%h --name-only -- ':(glob)**/*.pem' ':(glob)**/*.key' ':(glob)**/*.agekey' ':(glob)**/.env' ':(glob)**/*.password'` | `<repo>` | 0 | PASS |
| dormant-role-syntax | `<repo>/.venv/bin/ansible-playbook audit-dormant-role.yaml --syntax-check` | `<snapshot>/ansible` | 0 | PASS |
| python-ast | `<repo>/.venv/bin/python -B -c 'import ast; from pathlib import Path; files=sorted(Path('"'"'scripts'"'"').glob('"'"'*.py'"'"'))+list(Path('"'"'ansible/roles'"'"').glob('"'"'*/files/*.py'"'"')); [ast.parse(p.read_text(), filename=str(p)) for p in files]; print(len(files), '"'"'Python files parsed'"'"')'` | `<snapshot>` | 0 | PASS |
| collection-versions | `<repo>/.venv/bin/ansible-galaxy collection list -p <home>/.ansible/collections` | `<snapshot>/ansible` | 0 | PASS |

## Key output

The config check reports 76 keys and 12 example overrides. Both playbooks list tasks without connecting to Pi. The deployment task list and the no-match scan prove the dormant role is unreachable through the current playbooks. Its isolated synthetic import parses. Both default and all-profile Compose models validate and list homeassistant, mosquitto and zigbee2mqtt. No daemon connection or container start is needed. Ansible lint reports `0 failure(s), 0 warning(s) in 139 files processed of 160 encountered`; a PATH-adjustment warning is emitted before that summary. The prior linter attempt emitted the same PATH warning plus `OSError: Cache directory <home>/.ansible is not writable`. Full streams, setup overrides and observed collection versions are in [validation-results.yaml](../inventory/validation-results.yaml).

## Skipped

| Check | Reason |
| --- | --- |
| Provisioning, execution or check mode | Would run host commands or attempt changes, prohibited by scope. No Pi was accessed. |
| Pi systemd, Docker runtime, bindings, authentication, performance and logs | No target session. Containers, services and package commands were excluded. |
| Real host overrides and secret inspection | No target host configuration or credentials requested or read. |
| Image fetch, artifact SBOM, package/runtime CVE verification | No image pulls or dependency installs. Source manifests were reviewed separately. |
| Backup, retention and restore drill | Requires a target, repository secrets and writable test state. |
| Mutating format, fix and setup recipes | Would write implementation files or install dependencies. |
| Full secret-history scan | Filename-oriented history check only. No scanner executed. |
