# 01 — Architecture Overview, Node Inventory & Pre-Checks

## 1.1 Cluster Specifications

| Parameter | Reference Value |
|---|---|
| **OpenShift Release** | Red Hat OpenShift 5.0.4 (OVE) — Kubernetes `v1.36.6` / RHCOS `10.2` (`EL10.2`) |
| **Install Method** | User-Provisioned Infrastructure (UPI) on KVM (`platform: none: {}`) |
| **Cluster Name / Base Domain** | `ocp-virt` / `example.com` (FQDN zone: `ocp-virt.example.com`) |
| **Hypervisor & Virtual Bridge** | `kvm-host-01` — Linux bridge `br-ocp-mgmt` (`192.168.50.0/24`, GW `192.168.50.1`) |
| **Pod / Service CIDRs** | Pod: `10.128.0.0/14` (`/23` host prefix) \| Service: `172.30.0.0/16` (`OVNKubernetes`) |
| **Infrastructure Nodes OS** | Ubuntu 24.04 LTS (Noble Numbat) |

---

## 1.2 IP Allocation & Sizing Matrix

| Node / Record | FQDN | IP Address | Specs / OS | Role / Ports |
|---|---|---|---|---|
| **Bastion** | `bastion-01.ocp-virt.example.com` | `192.168.50.101` | Ubuntu 24.04 LTS | `oc`, `openshift-install`, Nginx (`:80`, `:8080`) |
| **CoreDNS** | `core-dns-01.ocp-virt.example.com` | `192.168.50.102` | Ubuntu 24.04 LTS | Docker CoreDNS (`:53` TCP/UDP) |
| **HAProxy 01** | `haproxy-01.ocp-virt.example.com` | `192.168.50.103` | Ubuntu 24.04 LTS | HAProxy + Keepalived MASTER (Prio 200) |
| **HAProxy 02** | `haproxy-02.ocp-virt.example.com` | `192.168.50.104` | Ubuntu 24.04 LTS | HAProxy + Keepalived BACKUP (Prio 100) |
| **API & Ingress VIP** | `api.ocp-virt.example.com`, `api-int.ocp-virt.example.com`, `*.apps.ocp-virt.example.com` | `192.168.50.105` | Keepalived VIP (VRID 51) | `:6443` (API), `:22623` (MCS), `:443` (HTTPS), `:80` (HTTP), `:8000` (Stats) |
| **NTP Server** | `ntp-01.ocp-virt.example.com` | `192.168.50.106` | Ubuntu 24.04 LTS | Chrony NTP (`:123/UDP`) + KVM PHC0 |
| **Master 01** | `ocp-master-01.ocp-virt.example.com` | `192.168.50.108` | 8 vCPU, 16 GB, 150 GB / RHCOS 10.2 | Control Plane / `etcd` |
| **Master 02** | `ocp-master-02.ocp-virt.example.com` | `192.168.50.109` | 8 vCPU, 16 GB, 150 GB / RHCOS 10.2 | Control Plane / `etcd` |
| **Master 03** | `ocp-master-03.ocp-virt.example.com` | `192.168.50.110` | 8 vCPU, 16 GB, 150 GB / RHCOS 10.2 | Control Plane / `etcd` |
| **Worker 01 (KVM)** | `ocp-worker-01.ocp-virt.example.com` | `192.168.50.111` | 8 vCPU, 16 GB, 150 GB / RHCOS 10.2 | Compute & Ingress Router |
| **Worker 02 (KVM)** | `ocp-worker-02.ocp-virt.example.com` | `192.168.50.112` | 8 vCPU, 16 GB, 150 GB / RHCOS 10.2 | Compute & Ingress Router |
| **Bootstrap (Temp)** | `ocp-bootstrap.ocp-virt.example.com` | `192.168.50.113` | 8 vCPU, 16 GB, 150 GB / RHCOS | Temporary Day-0 bootstrap node |
| **Worker 03 (Day-2 BM)** | `ocp-worker-03.ocp-virt.example.com` | `192.168.50.114` | Physical Bare-Metal / RHCOS 10.2 | OpenShift Virtualization & NetApp FC |
| **Worker 04 (Day-2 BM)** | `ocp-worker-04.ocp-virt.example.com` | `192.168.50.115` | Physical Bare-Metal / RHCOS 10.2 | OpenShift Virtualization & NetApp FC |

---

## 1.3 Critical Pre-Checks & Environment Gotchas

Verify the following on your Ubuntu 24.04 infrastructure VMs (`192.168.50.101`–`.106`) before starting:

1. **Free Port 53 from `systemd-resolved` on `core-dns-01`:**
   Ubuntu 24.04 binds `systemd-resolved` to `127.0.0.53:53` by default. Set `DNSStubListener=no` before starting the CoreDNS Docker container on `0.0.0.0:53`.
2. **CIS Hardened Base Image Artifacts:**
   Hardened VM templates often contain a leftover `127.0.1.1 ubuntu-template` entry in `/etc/hosts` and mask `nginx.service` (`/etc/systemd/system/nginx.service -> /dev/null`). Remove stale `127.0.1.1` entries on all nodes and run `systemctl unmask nginx` on `bastion-01`.
3. **Keepalived v2.2.8+ VRRP Password Limit:**
   Keepalived restricts VRRP `PASS` strings to **8 characters** (`keepalived -t` exits with code 5 if longer) and requires `enable_script_security` under `global_defs`.
4. **Firewalled Outbound `UDP/123` (NTP):**
   If your datacenter firewall blocks outbound `UDP/123` to internet NTP pools, enable the KVM Precision Hardware Clock (`ptp_kvm` -> `/dev/ptp0`) on `ntp-01` alongside upstream NTP servers so `ntp-01` stays synced via the hypervisor hardware clock (Stratum 2) and serves Stratum 3 time to all OpenShift nodes.
5. **Custom SSH Ports:**
   If your infrastructure nodes use a hardened SSH port, pass `-p <PORT>` on SSH commands between infra servers (RHCOS OpenShift nodes always use standard SSH port `22`).
