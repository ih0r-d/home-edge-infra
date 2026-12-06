# Current architecture

[Audit index](README.md) · [Українська](../uk/current-architecture.md)

Bootstrap configures one local Ubuntu host using sudo with an explicit Ubuntu 24.04/aarch64 preflight. Management originates on the Pi, normally via SSH after installation. APT, GHCR/Docker Hub and Tailscale cross the residential trust boundary. LAN and IPv6 reachability follow actual network and firewall configuration. Tailscale enrollment, grants and remote clients are external to this repository.

The two playbooks have distinct boundaries. Bootstrap prepares the OS and native services. Deploy preflights a running Docker engine and the mount then initializes smart-home files. The broker password generator invokes a temporary helper container, so deploy can pull an image and run a transient container even though it never starts the application stack. A separate manual Compose invocation may run the stack. The worktree role models reconciliation but no playbook imports it. Restic sees selected paths only. Application state, device identity and external network policy are operator responsibilities.

[ansible/inventory.yaml:2-8](../../../ansible/inventory.yaml#L2-L8) · [ansible/playbooks/tasks/preflight.yaml:2-15](../../../ansible/playbooks/tasks/preflight.yaml#L2-L15) · [ansible/playbooks/tasks/provisioning.yaml:2-53](../../../ansible/playbooks/tasks/provisioning.yaml#L2-L53) · [ansible/playbooks/tasks/deployment.yaml:2-25](../../../ansible/playbooks/tasks/deployment.yaml#L2-L25) · [ansible/playbooks/tasks/deployment-summary.yaml:2-20](../../../ansible/playbooks/tasks/deployment-summary.yaml#L2-L20) · [ansible/roles/mosquitto/files/generate-passwords.py:106-126](../../../ansible/roles/mosquitto/files/generate-passwords.py#L106-L126)

## System context

```mermaid
flowchart LR
  Op[Operator with SSH client] --> |LAN or tailnet| Pi[Current target: Raspberry Pi]
  Pi --> |APT and image downloads| Public[Ubuntu, vendor APT and image registries]
  Pi <-->|Optional manual enrollment| TS[Tailscale control and relay services]
  Pi --> |Optional encrypted snapshots| Vault[Operator-selected Restic repository]
  Clients[Optional LAN and tailnet clients] --> Pi
  Pi -.-> Future[Proposed independent application hosting]
  classDef proposed stroke-dasharray: 5 5,stroke:#7651a1
  class Future proposed
```

[Shared diagram source](../assets/diagrams/system-context.mmd)

## Component architecture

```mermaid
flowchart TD
  J[Current: Just with local Ansible] --> B[Bootstrap]
  J --> P[Deploy preparation]
  B --> O[Base Ubuntu and SSD mount]
  B --> S[SSH, UFW and APT policy]
  B --> E[Docker, containerd and Compose]
  B --> N[Optional: Tailscale, Samba, Cockpit, Restic]
  P --> C[Common paths and smart-home configuration]
  P --> H[Temporary Mosquitto password helper container]
  C --> F[SSD configuration and host credentials]
  M[Manual Compose entry point] --> A[Smart-home application containers]
  F --> A
  W[Dormant worktree services_deploy role] -. no caller .-> E
  X[Proposed: independent application workspaces] -.-> E
```

[Shared diagram source](../assets/diagrams/component-architecture.mmd)

## Deployment topology

```mermaid
flowchart LR
  Outside[LAN and CGNAT tailnet peers] --> Pi
  subgraph Pi[Single ARM64 Pi · runtime unverified]
    subgraph OS[Ubuntu 24.04 · microSD]
      Ansible[Local controller and sudo]
      Host[Native systemd services and sockets]
      Docker[Rootful Docker and containerd]
      Ansible --> Host
      Ansible --> Docker
    end
    subgraph SSD[ext4 SSD at /srv]
      Engine[Docker and containerd roots]
      Data[Service binds, personal share and apps directory]
    end
    Docker --> Engine
    Docker -. manual Compose .-> HA[Host-network Home Assistant]
    Docker -. manual Compose .-> MQ[Mosquitto and optional Zigbee2MQTT]
    HA --> Data
    MQ --> Data
    Host --> Data
  end
```

[Shared diagram source](../assets/diagrams/deployment.mmd)

## Service dependencies

```mermaid
flowchart LR
  SSD[Current configuration: correct SSD mount] --> C[containerd]
  SSD --> D[Docker service and socket]
  SSD --> S[Optional Samba]
  SSD --> B[Optional Restic]
  C --> D
  D --> G[Temporary Mosquitto password helper]
  G --> M[Manually started Mosquitto]
  M --> |Depends on service healthy| HA[Manually started Home Assistant]
  M --> |Depends on service healthy| Z[Optional manual Zigbee2MQTT]
  USB[Optional serial coordinator] --> Z
  TS[Optional enrolled Tailscale] -. remote access .-> SSH[Host SSH]
  TS -. remote access .-> CP[Optional Cockpit]
  TS -. remote access .-> S
```

[Shared diagram source](../assets/diagrams/service-dependencies.mmd)

## Configuration flow

```mermaid
flowchart TD
  R[Role defaults] --> A[Ansible variable resolution]
  D[Repository config/defaults] --> A
  H[Operator host config] --> A
  E[Extra vars · highest precedence] --> A
  V[Read-only Python validator] --> D
  V --> X[Example and explicit override arguments]
  H -. validator not called by playbooks .-> V
  A --> T[Role asserts and templates]
  T --> U[Managed OS and service state]
  T --> I[Initialize-once application YAMLS]
  T --> S[Credential files and Mosquitto database]
  T -. dormant renderer .-> ENV[Compose .env]
  ENV --> CO[Compose interpolation]
  AM[Ambient process environment] --> CO
  CO --> Def[Manual Compose model · runtime unverified]
```

[Shared diagram source](../assets/diagrams/configuration-flow.mmd)

## Network and security boundaries

```mermaid
flowchart LR
  LAN[LAN or reachable IPv6] --> UF[Host input policy · UFW]
  Tail[Tailnet peers] --> T[tailscale0 · external ACLs unverified]
  T --> UF
  UF --> SSH[TCP 22 SSH]
  UF --> SMB[Optional TCP 445 Samba]
  UF --> CP[Optional TCP 9090 Cockpit HTTPS]
  UF --> HA[TCP 8123 Home Assistant · host network]
  HA --> MQ[TCP 127.0.0.1:1883 · MQTT publish]
  Loop[Local operator] --> Z[TCP 127.0.0.1:8080 · optional frontend publish]
  FW[Docker forwarding and NAT policy] --> MQ
  FW --> Z
  subgraph Bridge[Current smart-home Docker bridge]
    B[Mosquitto TCP 1883]
    F[Optional Zigbee2MQTT TCP 8080]
    F --> B
  end
  MQ --> B
  Z --> F
```

[Shared diagram source](../assets/diagrams/network-security.mmd)

## Storage boundaries

```mermaid
flowchart LR
  subgraph SD[System microSD]
    E[/etc configuration and secrets/]
    L[/var/log and Restic cache/]
  end
  subgraph SSD[Expected SSD · /srv]
    R[Engine roots]
    S[Service config and data]
    P[Personal share]
    A[Apps directory placeholder]
    B[Backups directory placeholder]
  end
  M[UUID fstab and unit guards] --> SSD
  E --> BK[Optional Restic live-file backup]
  S --> BK
  P --> BK
  A --> BK
  BK --> OUT[Operator-selected repository]
  BK -. proposed default .-> OFF[Off-device immutable or offline copy]
  R -. rebuild and separately export chosen volumes .-> OFF
```

[Shared diagram source](../assets/diagrams/storage.mmd)

## Provisioning sequence

```mermaid
sequenceDiagram
  actor Operator
  participant Just
  participant Ansible
  participant Host as Ubuntu host
  participant SSD
  participant Docker
  Operator->>Just: bootstrap with sudo approval
  Just->>Ansible: Local inventory
  Ansible->>Host: Facts and host overrides
  Ansible->>Host: Base packages, hostname, locale and time
  Ansible->>SSD: Check UUID and ext4, mount and create paths
  Ansible->>Host: SSH, UFW and unattended APT
  Ansible->>Docker: Install packages, configure roots and unit guards
  Ansible->>Host: Optional Tailscale, Samba, Cockpit and Restic
  Operator->>Host: Manual Tailscale login, Samba password and Restic initialization
  Note over Host,SSD: Expected flow. Pi runtime unverified.
```

[Shared diagram source](../assets/diagrams/provisioning.mmd)

## Application lifecycle

```mermaid
sequenceDiagram
  actor Operator
  participant Play as Current deploy playbook
  participant Files as SSD configs and secrets
  participant Compose
  participant Proposed as Proposed release workflow
  Operator->>Play: deploy
  Play->>Play: Verify mount UUID, Docker root and runtime
  Play->>Files: Prepare Mosquitto, HA, optional Zigbee
  Play-->>Operator: Infrastructure summary, containers_deployed false
  Operator->>Compose: Manual compose action if desired
  Compose->>Files: Bind existing paths
  Note over Play,Compose: Dormant reconciliation role has no playbook caller
  Operator-->>Proposed: Stage verified release and acquire lock
  Proposed-->>Proposed: Health gate, commit or recover prior release
  Note over Proposed: Proposed behavior only.
```

[Shared diagram source](../assets/diagrams/application-lifecycle.mmd)
