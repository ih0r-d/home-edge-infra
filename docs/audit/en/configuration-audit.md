# Configuration management audit

[Audit index](README.md) · [Українська](../uk/configuration-audit.md)

## Precedence and validation

Role defaults are lowest for role settings. `include_vars` reads the modular YAML directory and then the optional local `/etc/home-pi-infra/config.yaml`; the host file wins across the two includes under normal replacement semantics. Dictionary data has no project-defined deep merge or list merge. Ansible extra vars can override both, while facts and registered values are produced during execution. The privileged local controller reads the host overrides directly. File checks validate type and symlink at the leaf, but omit owner, mode, parent safety and content schema. The sole default example is incomplete for real provisioning because it intentionally leaves the SSD UUID empty.

The standalone validator found 76 unique keys and 12 example overrides. It rejects duplicate top-level defaults across files and non-string or repeated YAML mapping keys through its custom loader, and rejects unknown root keys in the example or explicitly passed override files. It does not check scalar types, range, CIDRs, symlink targets, schema versions, merge semantics of Ansible, or secret schema. The playbooks do not invoke it. Asserts are distributed, including version syntax, boolean requirements, exact paths, SSH port 22, selected Cockpit/Zigbee port conflicts and device validation. They cannot catch an ignored misspelling globally. Zigbee's existing config is preserved and may diverge from validated variables.

## Effective values and drift

Compose is a separate configuration namespace. Its declared fallbacks and shell interpolation can differ from modular Ansible values. The dormant role writes .env root-owned 0644 without dotenv quoting, then validates the default profile configuration. Its controlled flags overlap with `COMPOSE_PROFILES`, and its fixed project name can differ from manual CLI overrides. `.env.example` omits the two fingerprint fields. The Compose models hard-code paths below the base services path and pin container ports and UID. A valid UFW permitted port is distinct from a bound host address. The backup repository locator can be sensitive even when password material is stored separately.

Remove HA, Zigbee and camera-era configuration keys after preserving runtime state. Retire `*_enabled` assumptions that force two apps. Remove legacy Cockpit reserved camera ports unless an operator independently uses them. Separate platform, optional module and user deployment schemas. Give each field an owner, constraints, documented precedence and migration rules. Validate the merged configuration and render a stageable release descriptor, with secret paths rather than values and clean shell input. Describe which files are declarative, create-once or runtime-owned.

[Findings CFG-01, APP-02, APP-03](findings-register.md) · [Flow diagram](current-architecture.md#configuration-flow)

[ansible/playbooks/tasks/configuration.yaml:2-25](../../../ansible/playbooks/tasks/configuration.yaml#L2-L25) · [scripts/validate-config.py:17-119](../../../scripts/validate-config.py#L17-L119) · [ansible/roles/services_common/tasks/validate.yaml:2-79](../../../ansible/roles/services_common/tasks/validate.yaml#L2-L79) · [ansible/roles/services_deploy/templates/compose.env.j2:4-22](../../../ansible/roles/services_deploy/templates/compose.env.j2#L4-L22) · [services/docker-compose.smart-home.yaml:15-149](../../../services/docker-compose.smart-home.yaml#L15-L149)
