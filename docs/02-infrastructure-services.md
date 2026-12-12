# 02 — Infrastructure Services Configuration

Configure the three foundational services in order: **CoreDNS**, **HAProxy + Keepalived**, and **Chrony NTP**, then lock Netplan on all infrastructure nodes to use CoreDNS exclusively.

---

## 2.1 CoreDNS Node (`core-dns-01.ocp-virt.example.com` — `192.168.50.102`)

```mermaid
flowchart LR
    CLIENTS["Cluster & Infra Nodes<br/>Nameserver: 192.168.50.102"] -->|":53 TCP/UDP"| CDNS["CoreDNS Container<br/>core-dns-01 (192.168.50.102)"]
    CDNS --> FWD["Forward Zone<br/>ocp-virt.example.com:53<br/>api / api-int / *.apps -> .105"]
    CDNS --> REV["Reverse PTR Zone<br/>50.168.192.in-addr.arpa:53<br/>PTR .101-.115 -> FQDNs"]
    CDNS --> UP["Catch-All Forwarder<br/>.:53 -> 8.8.8.8 / 1.1.1.1<br/>quay.io, registry.redhat.io"]
```

### Step 1: Set Hostname, Clean `/etc/hosts`, and Free Port 53

```bash
hostnamectl set-hostname core-dns-01.ocp-virt.example.com

cat > /etc/hosts <<'EOF'
127.0.0.1 localhost
192.168.50.102 core-dns-01.ocp-virt.example.com core-dns-01

::1     ip6-localhost ip6-loopback
fe00::0 ip6-localnet
ff00::0 ip6-mcastprefix
ff02::1 ip6-allnodes
ff02::2 ip6-allrouters
EOF

mkdir -p /etc/systemd/resolved.conf.d
cat > /etc/systemd/resolved.conf.d/nostub.conf <<'EOF'
[Resolve]
DNS=192.168.50.102
Domains=ocp-virt.example.com
DNSStubListener=no
EOF

ln -sf /run/systemd/resolve/resolv.conf /etc/resolv.conf
systemctl restart systemd-resolved
ss -tulpn | grep ':53 ' || echo "Port 53 free"
```

### Step 2: Install Docker Engine

```bash
sudo apt update
sudo apt install -y ca-certificates curl bind9-dnsutils
sudo install -m 0755 -d /etc/apt/keyrings
sudo curl -fsSL https://download.docker.com/linux/ubuntu/gpg -o /etc/apt/keyrings/docker.asc
sudo chmod a+r /etc/apt/keyrings/docker.asc

sudo tee /etc/apt/sources.list.d/docker.sources <<EOF
Types: deb
URIs: https://download.docker.com/linux/ubuntu
Suites: $(. /etc/os-release && echo "${UBUNTU_CODENAME:-$VERSION_CODENAME}")
Components: stable
Signed-By: /etc/apt/keyrings/docker.asc
EOF

sudo apt update
sudo apt install -y docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin
sudo systemctl enable docker --now
```

### Step 3: Deploy CoreDNS Configuration & Start Container

Copy the sanitized zone files from this repository:
- [`configs/coredns/Corefile`](../configs/coredns/Corefile) -> `/data/coredns/Corefile`
- [`configs/coredns/db.ocp-virt.example.com`](../configs/coredns/db.ocp-virt.example.com) -> `/data/coredns/db.ocp-virt.example.com`
- [`configs/coredns/db.192.168.50`](../configs/coredns/db.192.168.50) -> `/data/coredns/db.192.168.50`
- [`scripts/coredns-run.sh`](../scripts/coredns-run.sh) -> `/data/coredns.sh`

> **Best Practice:** Notice `Corefile` scopes the authoritative forward zone strictly to `ocp-virt.example.com:53` (rather than the parent base domain `example.com:53`) so external lookups under the parent domain still resolve upstream.

```bash
mkdir -p /data/coredns
# Place Corefile, db.ocp-virt.example.com, db.192.168.50 in /data/coredns/
docker pull coredns/coredns:latest
chmod +x /data/coredns.sh
/data/coredns.sh

# Validate forward, wildcard, and reverse PTR lookups
dig +short @192.168.50.102 api.ocp-virt.example.com
dig +short @192.168.50.102 api-int.ocp-virt.example.com
dig +short @192.168.50.102 console-openshift-console.apps.ocp-virt.example.com
dig +short @192.168.50.102 -x 192.168.50.108
```

---

## 2.2 HAProxy + Keepalived HA Load Balancers (`192.168.50.103` & `.104`)

```mermaid
flowchart LR
    VIP["Keepalived Floating VIP<br/>192.168.50.105/24 (VRID 51)"] --> M["haproxy-01 (MASTER, Prio 200)<br/>192.168.50.103<br/>check_haproxy.sh (-150)"]
    VIP -. "Failover (~7s)" .-> B["haproxy-02 (BACKUP, Prio 100)<br/>192.168.50.104"]
    M <--> |"Unicast VRRP 1s"| B
    M & B -->|":6443 API & :22623 MCS"| CP["ocp-master-01..03 (.108-.110)<br/>+ ocp-bootstrap (.113 Day-0)"]
    M & B -->|":443 HTTPS & :80 HTTP"| WK["ocp-worker-01..02 (.111-.112)"]
```

### Step 1: Install Packages & Enable Kernel Tuning (Both Nodes)

```bash
# On 192.168.50.103:
hostnamectl set-hostname haproxy-01.ocp-virt.example.com
# On 192.168.50.104:
hostnamectl set-hostname haproxy-02.ocp-virt.example.com

# On both servers:
sudo apt update && sudo apt install -y haproxy keepalived
sudo systemctl enable haproxy keepalived

cat >> /etc/sysctl.conf <<'EOF'
net.ipv4.ip_nonlocal_bind = 1
net.ipv4.tcp_tw_reuse = 1
net.ipv4.tcp_keepalive_time = 600
net.ipv4.tcp_keepalive_intvl = 75
net.ipv4.tcp_keepalive_probes = 9
EOF
sudo sysctl --system
```

### Step 2: Deploy Keepalived & HAProxy Configurations

1. Copy [`configs/keepalived/check_haproxy.sh`](../configs/keepalived/check_haproxy.sh) to `/etc/keepalived/check_haproxy.sh` on **both** nodes and set `chmod 755 /etc/keepalived/check_haproxy.sh`.
2. Copy [`configs/keepalived/keepalived-master.conf`](../configs/keepalived/keepalived-master.conf) to `/etc/keepalived/keepalived.conf` on `haproxy-01`.
3. Copy [`configs/keepalived/keepalived-backup.conf`](../configs/keepalived/keepalived-backup.conf) to `/etc/keepalived/keepalived.conf` on `haproxy-02`.
4. Copy [`configs/haproxy/haproxy.cfg`](../configs/haproxy/haproxy.cfg) to `/etc/haproxy/haproxy.cfg` on **both** nodes and replace `<CHANGE_ME_STRONG_PASSWORD>` on the `stats auth` line.

### Step 3: Validate Syntax, Restart & Test Failover

```bash
haproxy -c -f /etc/haproxy/haproxy.cfg
keepalived -t -f /etc/keepalived/keepalived.conf
systemctl restart haproxy keepalived

# Confirm VIP 192.168.50.105/24 is attached to haproxy-01
ip -4 addr show dev enp1s0

# Failover validation:
# 1. Stop haproxy on haproxy-01 -> VIP moves to haproxy-02 in ~7s -> HTTP 200 on :8000/monitoring
# 2. Start haproxy on haproxy-01 -> VIP returns to haproxy-01 -> HTTP 200
```

---

## 2.3 Chrony NTP Server & Time Sync (`ntp-01.ocp-virt.example.com` — `192.168.50.106`)

```mermaid
flowchart LR
    EXT["Upstream NTP Pool<br/>0.pool.ntp.org / 1.pool.ntp.org"] --> NTP["ntp-01.ocp-virt.example.com<br/>192.168.50.106 (:123/UDP)<br/>allow 192.168.50.0/24"]
    PHC["KVM Hardware Clock<br/>/dev/ptp0 (ptp_kvm, Stratum 2)<br/>Active if UDP/123 firewalled"] --> NTP
    NTP --> INFRA["Ubuntu Infra Nodes<br/>bastion, coredns, haproxy-01/02"]
    NTP --> RHCOS["OpenShift 5.0.4 RHCOS Nodes<br/>via 99-master/worker-chrony MC"]
```

### Step 1: Configure `ntp-01`

```bash
hostnamectl set-hostname ntp-01.ocp-virt.example.com
echo ptp_kvm > /etc/modules-load.d/ptp_kvm.conf && modprobe ptp_kvm

# Copy configs/ntp/chrony-server.conf to /etc/chrony/chrony.conf
systemctl enable --now chrony && systemctl restart chrony
```

### Step 2: Configure Chrony Clients on Other Infra Nodes

Copy [`configs/ntp/chrony-client.conf`](../configs/ntp/chrony-client.conf) to `/etc/chrony/chrony.conf` on `bastion-01`, `core-dns-01`, `haproxy-01`, and `haproxy-02`, then run:

```bash
systemctl restart chrony
```

### Step 3: Verify Sync & Connected Clients

```bash
# On ntp-01:
chronyc sources
chronyc clients
```

---

## 2.4 Lock CoreDNS in Netplan on All Infrastructure Servers

Update `/etc/netplan/50-cloud-init.yaml` on `.101`, `.102`, `.103`, `.104`, and `.106` so `192.168.50.102` is the **sole** configured nameserver (do not leave `8.8.8.8` in host Netplan or `systemd-resolved` may bypass CoreDNS for internal `*.ocp-virt.example.com` lookups):

```yaml
network:
  version: 2
  ethernets:
    enp1s0:
      addresses:
        - "192.168.50.101/24"   # Set each node's respective IP (.101, .102, .103, .104, .106)
      nameservers:
        addresses:
          - 192.168.50.102
        search:
          - ocp-virt.example.com
      routes:
        - to: "default"
          via: "192.168.50.1"
```

```bash
chmod 600 /etc/netplan/50-cloud-init.yaml && netplan apply
```
