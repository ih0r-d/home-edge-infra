# Home Pi Infra

An Ansible-managed Personal Edge Server foundation for Raspberry Pi 5 and Ubuntu Server 24.04 LTS ARM64. The system runs on microSD, with Docker, containerd and persistent workload data on a dedicated SSD.

`just bootstrap` provisions the host. `just deploy` verifies platform readiness after bootstrap. Application owners can run independent Compose projects or native systemd services on the Pi.

- [Architecture, configuration and migration](docs/architecture.md)
- [Архітектура, конфігурація та міграція](docs/architecture.uk.md)
- [Installation](docs/installation.md) · [Встановлення](docs/installation.uk.md)
- [Updates and recovery](docs/recovery.md) · [Оновлення та відновлення](docs/recovery.uk.md)
- [Raspberry Pi acceptance checklist](docs/acceptance.md) · [Приймальний список Raspberry Pi](docs/acceptance.uk.md)
- [Historical repository audit](docs/audit/en/README.md)
