# Red Hat OpenShift 5.0.4 (OVE) — Production UPI Deployment on KVM & Bare-Metal

[![OpenShift](https://img.shields.io/badge/OpenShift-5.0.4%20(OVE)-EE0000?logo=redhatopenshift&logoColor=white)](https://docs.redhat.com/en/documentation/openshift_container_platform/)
[![Kubernetes](https://img.shields.io/badge/Kubernetes-v1.36.6-326CE5?logo=kubernetes&logoColor=white)](https://kubernetes.io/)
[![RHCOS](https://img.shields.io/badge/RHCOS-10.2-CC0000?logo=redhat&logoColor=white)](https://docs.redhat.com/)
[![Storage](https://img.shields.io/badge/NetApp%20Trident-v26.10.2%20(ONTAP%20SAN%2FFCP)-0067C5)](https://docs.netapp.com/us-en/trident/)
[![License: MIT](https://img.shields.io/badge/License-MIT-green.svg)](LICENSE)

An end-to-end, battle-tested **User-Provisioned Infrastructure (UPI)** production runbook and configuration repository for deploying **Red Hat OpenShift 5.0.4 (OpenShift Virtualization Engine / OVE)** on **KVM** with hybrid **physical bare-metal worker scale-out** and **NetApp ONTAP SAN (Fibre Channel)** storage via **NetApp Trident**.

---

## Highlights & Engineering Solutions

- **High-Availability Infrastructure Tier (Ubuntu 24.04 LTS):**
  - Containerized **CoreDNS** with strictly scoped cluster forward (`ocp-virt.example.com`) and reverse PTR zones.
  - **Active/Backup HAProxy + Keepalived (Unicast VRRP)** providing a floating VIP for API (`:6443`), Machine Config Server (`:22623`), and Ingress (`:80/:443`) with ~7-second automated failover.
  - **Chrony NTP with KVM Precision Hardware Clock (`ptp_kvm` / `/dev/ptp0`) fallback**, keeping `etcd` Raft leases and TLS certificates synchronized even when outbound `UDP/123` is blocked by datacenter firewalls.
- **Fast, Repeatable RHCOS Node Provisioning:**
  - Parameterized HTTP auto-install scripts (`/b`, `/m1`–`/m3`, `/w1`–`/w4`) served via Bastion Nginx to eliminate manual typing inside clipboard-less VNC/VGA consoles — plus interactive `nmtui`, standalone `nmcli`, and unattended GRUB kernel boot alternatives.
- **Hybrid Day-2 Bare-Metal Scale-Out:**
  - Fresh `worker.ign` extraction from the live cluster (`secret/worker-user-data-managed`), multi-NIC/multi-disk targeting, two-wave CSR approval, and optional IngressController scaling.
- **OpenShift Virtualization Storage & Alert Remediation:**
  - **NetApp Trident (`ontap-san` / 32G FCP + `multipathd`)** configured with `ReadWriteMany` + `Block` StorageProfile support for VM Live Migration, plus remediation for `CDINoDefaultStorageClass` and `VirtPlatformAutopilotDependencyMissing` alerts.

---

## Reference Architecture

```mermaid
flowchart TB
    subgraph Clients["Admin / CLI / Browser Clients"]
        USER["oc CLI (:6443) & Web Console (:443)"]
    end

    subgraph Upstream["External Registries & Upstream"]
        REG["quay.io / registry.redhat.io (:443) | DNS 8.8.8.8 | pool.ntp.org"]
    end

    subgraph KVM["KVM Hypervisor Host — kvm-host-01 (Bridge: br-ocp-mgmt | 192.168.50.0/24)"]
        direction TB

        subgraph Infra["Infrastructure Nodes (Ubuntu 24.04 LTS)"]
            BASTION["bastion-01<br/>192.168.50.101<br/>oc / openshift-install / Nginx (:80, :8080)"]
            DNS["core-dns-01<br/>192.168.50.102<br/>CoreDNS Docker (:53 TCP/UDP)"]
            NTP["ntp-01<br/>192.168.50.106<br/>Chrony (:123/UDP) + KVM PHC0"]
        end

        subgraph LB["HA Load Balancer Tier (HAProxy + Keepalived VRRP VRID 51)"]
            VIP["Floating VIP: 192.168.50.105<br/>api / api-int / *.apps.ocp-virt.example.com"]
            HAP1["haproxy-01 (MASTER Prio 200)<br/>192.168.50.103"]
            HAP2["haproxy-02 (BACKUP Prio 100)<br/>192.168.50.104"]
            VIP --> HAP1
            VIP -. "Failover (~7s)" .-> HAP2
            HAP1 <--> |"Unicast VRRP"| HAP2
        end

        subgraph OCP["OpenShift 5.0.4 Cluster — ocp-virt.example.com (Pod: 10.128.0.0/14 | Svc: 172.30.0.0/16)"]
            BOOT["ocp-bootstrap (Day-0 Temp)<br/>192.168.50.113<br/>Retired post-bootstrap"]

            subgraph CP["Control Plane — 3-Node etcd Quorum (mastersSchedulable: false)"]
                M1["ocp-master-01<br/>192.168.50.108<br/>8 vCPU | 16G | 150G"]
                M2["ocp-master-02<br/>192.168.50.109<br/>8 vCPU | 16G | 150G"]
                M3["ocp-master-03<br/>192.168.50.110<br/>8 vCPU | 16G | 150G"]
            end

            subgraph WK["Compute / Ingress & OpenShift Virtualization Workers"]
                W1["ocp-worker-01 (KVM)<br/>192.168.50.111<br/>Router Pod #1"]
                W2["ocp-worker-02 (KVM)<br/>192.168.50.112<br/>Router Pod #2"]
                W3["ocp-worker-03 (Day-2 Bare-Metal)<br/>192.168.50.114<br/>32G FC HBA + Multipath"]
                W4["ocp-worker-04 (Day-2 Bare-Metal)<br/>192.168.50.115<br/>32G FC HBA + Multipath"]
            end
        end
    end

    subgraph SAN["Enterprise Storage Tier"]
        NETAPP["NetApp ONTAP SAN (FCP)<br/>Trident CSI (RWX Block Live Migration)"]
    end

    USER --> VIP
    HAP1 & HAP2 -->|":6443 / :22623"| CP
    HAP1 & HAP2 -. "Day-0 Only" .-> BOOT
    HAP1 & HAP2 -->|":443 / :80"| WK
    W3 & W4 <-->|"32 Gbps FCP"| NETAPP
    Infra --> Upstream
```

---

## Reference Node Inventory (`192.168.50.0/24`)

> All hostnames, domains, IPs, credentials, and storage identifiers in this repository use sanitized RFC 1918 / RFC 2606 reference values. Replace them with your target environment values prior to deployment.

| Role | FQDN | IP Address | Specs / OS | Key Ports & Services |
|---|---|---|---|---|
| **Bastion** | `bastion-01.ocp-virt.example.com` | `192.168.50.101` | Ubuntu 24.04 LTS | `oc`, `openshift-install`, Nginx (`:80`, `:8080`) |
| **CoreDNS** | `core-dns-01.ocp-virt.example.com` | `192.168.50.102` | Ubuntu 24.04 LTS | Docker CoreDNS (`:53` TCP/UDP) |
| **HAProxy 01** | `haproxy-01.ocp-virt.example.com` | `192.168.50.103` | Ubuntu 24.04 LTS | HAProxy + Keepalived MASTER (Prio 200) |
| **HAProxy 02** | `haproxy-02.ocp-virt.example.com` | `192.168.50.104` | Ubuntu 24.04 LTS | HAProxy + Keepalived BACKUP (Prio 100) |
| **API & Ingress VIP** | `api` / `api-int` / `*.apps.ocp-virt.example.com` | `192.168.50.105` | Keepalived VRID 51 | `:6443`, `:22623`, `:443`, `:80`, `:8000` (Stats) |
| **NTP Server** | `ntp-01.ocp-virt.example.com` | `192.168.50.106` | Ubuntu 24.04 LTS | Chrony (`:123/UDP`) + KVM PHC0 (`/dev/ptp0`) |
| **Control Plane (x3)** | `ocp-master-01..03.ocp-virt.example.com` | `.108` – `.110` | 8 vCPU, 16 GB, 150 GB / RHCOS 10.2 | `kube-apiserver`, `etcd`, MCS |
| **KVM Workers (x2)** | `ocp-worker-01..02.ocp-virt.example.com` | `.111` – `.112` | 8 vCPU, 16 GB, 150 GB / RHCOS 10.2 | Ingress Router & Workloads |
| **Bootstrap (Temp)** | `ocp-bootstrap.ocp-virt.example.com` | `192.168.50.113` | 8 vCPU, 16 GB, 150 GB / RHCOS | Temporary Day-0 node (removed post-bootstrap) |
| **Bare-Metal Workers (Day-2)** | `ocp-worker-03..04.ocp-virt.example.com` | `.114` – `.115` | Physical Servers + 32G FC HBA / RHCOS 10.2 | OpenShift Virtualization VMs & NetApp SAN |

---

## Deployment Runbook Index

| Step | Guide | Summary |
|---|---|---|
| **01** | [Architecture & Pre-Checks](docs/01-architecture-and-prereqs.md) | Reference topology, sizing, Ubuntu 24.04 `systemd-resolved`, CIS hardening, and VRRP/NTP gotchas |
| **02** | [Infrastructure Services](docs/02-infrastructure-services.md) | CoreDNS (Docker), HAProxy + Keepalived HA failover, Chrony + KVM PHC0, Netplan DNS lock-in |
| **03** | [Bastion & Ignition Generation](docs/03-bastion-and-ignition.md) | OCP 5.0.4 CLI verification, `install-config.yaml`, Chrony MachineConfigs, Nginx hosting & post-install cleanup |
| **04** | [KVM Provisioning & RHCOS Install](docs/04-kvm-provisioning-and-install.md) | `virt-install` VM definitions + 3 RHCOS install methods (HTTP auto-script, `nmtui`, `nmcli`/GRUB) |
| **05** | [Bootstrap & Cluster Verification](docs/05-bootstrap-and-verification.md) | Two-stage Ignition flow, bootstrap handover, 2-wave CSR approval, `oc` cluster health verification |
| **06** | [Day-2 Worker Scale-Out](docs/06-day2-worker-scaleout.md) | Adding KVM & physical bare-metal workers, live `worker.ign` extraction, custom NIC/disk scripts, HAProxy updates |
| **07** | [Day-2 NetApp Trident & OVE Alerts](docs/07-day2-netapp-trident-and-ove.md) | ONTAP SAN/FCP `TridentBackendConfig`, default virt `StorageClass` (`RWX` Block), resolving OVE platform alerts |

---

## Repository Structure

```text
openshift-5-upi-kvm-deployment/
├── README.md
├── LICENSE
├── docs/
│   ├── 01-architecture-and-prereqs.md
│   ├── 02-infrastructure-services.md
│   ├── 03-bastion-and-ignition.md
│   ├── 04-kvm-provisioning-and-install.md
│   ├── 05-bootstrap-and-verification.md
│   ├── 06-day2-worker-scaleout.md
│   └── 07-day2-netapp-trident-and-ove.md
├── configs/
│   ├── coredns/
│   │   ├── Corefile
│   │   ├── db.ocp-virt.example.com
│   │   └── db.192.168.50
│   ├── haproxy/
│   │   └── haproxy.cfg
│   ├── keepalived/
│   │   ├── check_haproxy.sh
│   │   ├── keepalived-master.conf
│   │   └── keepalived-backup.conf
│   ├── ntp/
│   │   ├── chrony-server.conf
│   │   └── chrony-client.conf
│   ├── openshift/
│   │   ├── install-config.yaml.example
│   │   ├── 99-master-chrony.yaml
│   │   └── 99-worker-chrony.yaml
│   └── storage/
│       ├── trident-backend-config.yaml
│       └── storageclass-ontap-san.yaml
└── scripts/
    ├── coredns-run.sh
    └── generate_node_scripts.sh
```

---

## Security & Production Hardening Reminders

1. **Never commit real credentials:** Replace placeholders in `configs/openshift/install-config.yaml.example`, `configs/haproxy/haproxy.cfg`, and `configs/keepalived/keepalived-*.conf`.
2. **Clean up `bootstrap.ign` immediately post-bootstrap:** `bootstrap.ign` contains your pull secret and cluster bootstrap certificates. Delete `/var/www/html/bootstrap.ign`, disable Nginx `autoindex`, and stop or firewall Nginx once provisioning finishes.
3. **Scope CoreDNS strictly to your cluster subdomain:** Keep CoreDNS authoritative only for `ocp-virt.example.com` (never the root/TLD) so external resolution continues uninterrupted.

---

## License

Released under the [MIT License](LICENSE).
