# 03 — Bastion Preparation, Manifest Customization & Ignition Hosting

All commands below run on `bastion-01.ocp-virt.example.com` (`192.168.50.101`).

---

## 3.1 SSH Key & OpenShift 5.0.4 CLI / Installer Setup

```bash
hostnamectl set-hostname bastion-01.ocp-virt.example.com
ssh-keygen -t rsa -b 4096 -N "" -C "root@bastion-01.ocp-virt.example.com" -f /root/.ssh/id_rsa
eval "$(ssh-agent -s)"
ssh-add /root/.ssh/id_rsa

mkdir -p /opt/ocp/5.0.4/install-dir /opt/ocp/5.0.4/backup
cd /opt/ocp/5.0.4

BASE="https://mirror.openshift.com/pub/openshift-v5/amd64/clients/ocp/stable-5.0"
curl -fLO "$BASE/sha256sum.txt"
curl -fLO "$BASE/openshift-client-linux-5.0.4.tar.gz"
curl -fLO "$BASE/openshift-install-linux-5.0.4.tar.gz"
grep -E "openshift-(client|install)-linux-5.0.4.tar.gz$" sha256sum.txt | sha256sum -c -

tar -xzf openshift-client-linux-5.0.4.tar.gz
tar -xzf openshift-install-linux-5.0.4.tar.gz
cp -f oc kubectl openshift-install /usr/local/bin/
openshift-install version
```

---

## 3.2 Create `install-config.yaml` & Customize Manifests

1. Copy [`configs/openshift/install-config.yaml.example`](../configs/openshift/install-config.yaml.example) to `/opt/ocp/5.0.4/install-dir/install-config.yaml`.
2. Populate your Red Hat `pullSecret` (from `console.redhat.com`) and your `/root/.ssh/id_rsa.pub` key.
3. Back up `install-config.yaml` (it is consumed by `openshift-install`):

```bash
cp -a /opt/ocp/5.0.4/install-dir/install-config.yaml /opt/ocp/5.0.4/backup/install-config.yaml
```

4. Generate manifests, mark control-plane nodes unschedulable (`mastersSchedulable: false`), and inject the Chrony MachineConfigs so RHCOS nodes point `/etc/chrony.conf` to `192.168.50.106` on first boot:

```bash
openshift-install create manifests --dir=/opt/ocp/5.0.4/install-dir

sed -i 's/mastersSchedulable: true/mastersSchedulable: false/' \
  /opt/ocp/5.0.4/install-dir/manifests/cluster-scheduler-02-config.yaml

# Copy both Chrony MachineConfigs from configs/openshift/ into openshift/:
# - configs/openshift/99-master-chrony.yaml
# - configs/openshift/99-worker-chrony.yaml
cp 99-master-chrony.yaml 99-worker-chrony.yaml /opt/ocp/5.0.4/install-dir/openshift/
```

---

## 3.3 Generate Ignition Configs & Host via Nginx (`:80` & `:8080`)

```bash
openshift-install create ignition-configs --dir=/opt/ocp/5.0.4/install-dir
cp -a /opt/ocp/5.0.4/install-dir/auth /opt/ocp/5.0.4/install-dir/*.ign \
  /opt/ocp/5.0.4/install-dir/metadata.json /opt/ocp/5.0.4/backup/

mkdir -p /root/.kube
cp -f /opt/ocp/5.0.4/install-dir/auth/kubeconfig /root/.kube/config

apt install -y nginx && systemctl unmask nginx
cp -f /opt/ocp/5.0.4/install-dir/*.ign /var/www/html/
chmod 644 /var/www/html/*.ign

cat > /etc/nginx/sites-available/ocp-ignition <<'EOF'
server {
    listen 80 default_server;
    listen 8080 default_server;
    server_name bastion-01.ocp-virt.example.com 192.168.50.101 _;

    root /var/www/html;
    autoindex off;
    default_type application/json;

    location / {
        try_files $uri $uri/ =404;
    }
}
EOF

ln -sf /etc/nginx/sites-available/ocp-ignition /etc/nginx/sites-enabled/ocp-ignition
rm -f /etc/nginx/sites-enabled/default
nginx -t && systemctl enable --now nginx && systemctl restart nginx
```

---

## 3.4 Generate Short HTTP Auto-Install Scripts (`/b`, `/m1`..`/m3`, `/w1`..`/w2`)

Because `virt-manager` VNC/VGA consoles do not support clipboard paste into the RHCOS Live ISO text shell, generate short per-node shell scripts using [`scripts/generate_node_scripts.sh`](../scripts/generate_node_scripts.sh):

```bash
chmod +x /root/generate_node_scripts.sh
/root/generate_node_scripts.sh

# Verify HTTP 200 responses on all 6 scripts
for f in b m1 m2 m3 w1 w2; do
    printf "http://192.168.50.101/%-3s -> HTTP %s\n" "$f" \
      "$(curl -s -o /dev/null -w '%{http_code}' http://192.168.50.101/$f)"
done
```

| HTTP Script URL | Target VM | Static IP | FQDN | Ignition File |
|---|---|---|---|---|
| `http://192.168.50.101/b` | `ocp-virt-bootstrap` | `192.168.50.113/24` | `ocp-bootstrap.ocp-virt.example.com` | `bootstrap.ign` |
| `http://192.168.50.101/m1` | `ocp-virt-MASTER-01` | `192.168.50.108/24` | `ocp-master-01.ocp-virt.example.com` | `master.ign` |
| `http://192.168.50.101/m2` | `ocp-virt-MASTER-02` | `192.168.50.109/24` | `ocp-master-02.ocp-virt.example.com` | `master.ign` |
| `http://192.168.50.101/m3` | `ocp-virt-MASTER-03` | `192.168.50.110/24` | `ocp-master-03.ocp-virt.example.com` | `master.ign` |
| `http://192.168.50.101/w1` | `ocp-virt-WORKER-01` | `192.168.50.111/24` | `ocp-worker-01.ocp-virt.example.com` | `worker.ign` |
| `http://192.168.50.101/w2` | `ocp-virt-WORKER-02` | `192.168.50.112/24` | `ocp-worker-02.ocp-virt.example.com` | `worker.ign` |

> **Security Hardening (Post-Install):** Once `openshift-install wait-for bootstrap-complete` succeeds, immediately delete `/var/www/html/bootstrap.ign` (it contains your Red Hat pull secret and cluster bootstrap certificates). After all workers are provisioned, stop/disable Nginx until needed for Day-2 scale-out.
