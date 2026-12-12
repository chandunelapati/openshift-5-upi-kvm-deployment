# 06 — Day-2 Operations: Adding Worker Nodes (KVM & Bare-Metal Scale-Out)

Use this procedure to add additional KVM or physical bare-metal workers (illustrated below for `ocp-worker-03` at `192.168.50.114` and `ocp-worker-04` at `192.168.50.115`).

```mermaid
flowchart LR
    S1["1. CoreDNS A & PTR<br/>Add worker-03 (.114) & .115<br/>Bump SOA & restart coredns-01"] --> S2["2. Refresh worker.ign<br/>Extract live worker.ign from<br/>secret/worker-user-data-managed<br/>Generate /w3 & /w4"]
    S2 --> S3["3. Provision & Install<br/>Boot KVM VM or Bare-Metal ISO<br/>Run /w3 script (custom NIC/disk)<br/>or nmtui + reboot"]
    S3 --> S4["4. Approve 2x CSRs<br/>Wave 1 (client) & Wave 2 (serving)<br/>Verify Ready & MCP UPDATED"]
    S4 --> S5["5. Optional HAProxy<br/>If scaling IngressController >2,<br/>add workers to :80/:443 & reload"]
```

---

## Step 1: Add Forward (`A`) and Reverse (`PTR`) DNS Records on `core-dns-01`

Update `/data/coredns/db.ocp-virt.example.com` and `/data/coredns/db.192.168.50`, increment the SOA serial (e.g., `2026121001` -> `2026121101`), and restart CoreDNS:

```bash
# In /data/coredns/db.ocp-virt.example.com:
# ocp-worker-03   IN A    192.168.50.114
# ocp-worker-04   IN A    192.168.50.115

# In /data/coredns/db.192.168.50:
# 114     IN PTR  ocp-worker-03.ocp-virt.example.com.
# 115     IN PTR  ocp-worker-04.ocp-virt.example.com.

docker restart coredns-01

dig +short @192.168.50.102 ocp-worker-03.ocp-virt.example.com
dig +short @192.168.50.102 -x 192.168.50.114
```

> **IP Hygiene Note:** Avoid reusing the retired bootstrap IP (`192.168.50.113`) unless you have first removed its `A` and `PTR` records from CoreDNS and verified the bootstrap VM is permanently destroyed.

---

## Step 2: Extract a Fresh `worker.ign` from the Live Cluster

> **Important:** Weeks or months after initial installation, internal MCS CA certificates may have rotated. Always extract a fresh `worker.ign` directly from the live cluster rather than reusing the Day-0 file.

```bash
export KUBECONFIG=/opt/ocp/5.0.4/install-dir/auth/kubeconfig

oc extract -n openshift-machine-api secret/worker-user-data-managed \
  --keys=userData --to=- > /var/www/html/worker.ign

chown www-data:www-data /var/www/html/worker.ign
chmod 644 /var/www/html/worker.ign

curl -I http://192.168.50.101:8080/worker.ign
```

---

## Step 3: Generate Bare-Metal / KVM Auto-Install Scripts with Custom NIC & Disk

For physical bare-metal servers with multiple NICs (e.g., `eno16895`) and multiple storage drives (e.g., `/dev/sda` OS drive alongside SAN/data drives), uncomment the Day-2 entries in [`scripts/generate_node_scripts.sh`](../scripts/generate_node_scripts.sh) and run it on `bastion-01`:

```bash
# Inside /root/generate_node_scripts.sh:
# create_script "w3" "ocp-worker-03.${DOMAIN}" "192.168.50.114" "worker.ign" "eno16895" "/dev/sda"
# create_script "w4" "ocp-worker-04.${DOMAIN}" "192.168.50.115" "worker.ign" "eno16895" "/dev/sda"

bash /root/generate_node_scripts.sh
```

---

## Step 4: Boot the New Worker & Install RHCOS

- **Option A (HTTP Auto-Install Script):**
  ```bash
  sudo ip l set enp1s0 up
  sudo ip a a 192.168.50.250/24 dev enp1s0
  curl 192.168.50.101/w3 | sudo sh
  sudo reboot
  ```
- **Option B (Interactive `nmtui` + `coreos-installer`):**
  Configure static IP (`192.168.50.114/24`), gateway (`192.168.50.1`), DNS (`192.168.50.102`), search domain (`ocp-virt.example.com`), and hostname (`ocp-worker-03.ocp-virt.example.com`) via `sudo nmtui`, confirm your OS target disk with `lsblk` (`/dev/vda` on KVM, `/dev/sda` or `/dev/nvme0n1` on bare-metal), then run:
  ```bash
  TARGET_DISK="/dev/sda"   # Replace with /dev/vda on KVM or /dev/nvme0n1 on NVMe
  sudo coreos-installer install "$TARGET_DISK" --copy-network --insecure-ignition \
    --ignition-url http://192.168.50.101:8080/worker.ign
  sudo reboot
  ```

---

## Step 5: Approve Both CSR Waves & Verify

```bash
export KUBECONFIG=/opt/ocp/5.0.4/install-dir/auth/kubeconfig

# Wave 1 (client CSR):
oc get csr | grep -i pending
oc get csr -o go-template='{{range .items}}{{if not .status}}{{.metadata.name}}{{"\n"}}{{end}}{{end}}' | \
  xargs --no-run-if-empty oc adm certificate approve

# Wait ~45 seconds, then approve Wave 2 (kubelet-serving CSR):
oc get csr -o go-template='{{range .items}}{{if not .status}}{{.metadata.name}}{{"\n"}}{{end}}{{end}}' | \
  xargs --no-run-if-empty oc adm certificate approve

oc get nodes -o custom-columns=NAME:.metadata.name,STATUS:.status.conditions[-1].type,CPU:.status.capacity.cpu,MEM:.status.capacity.memory,KERNEL:.status.nodeInfo.kernelVersion
oc get mcp worker
```

---

## Step 6: (Optional) Scale IngressController & Add Worker to HAProxy

By default OpenShift runs 2 Ingress router pods. Only add Day-2 workers to HAProxy `:80`/`:443` backends if you scale `IngressController` replicas beyond 2:

```bash
oc patch ingresscontroller/default -n openshift-ingress-operator \
  --type=merge -p '{"spec":{"replicas":3}}'
```

Then uncomment the Day-2 worker lines under `ingress-router-443` and `ingress-router-80` in `/etc/haproxy/haproxy.cfg` on **both** `haproxy-01` and `haproxy-02`, validate, and reload:

```bash
haproxy -c -f /etc/haproxy/haproxy.cfg && systemctl reload haproxy
```
