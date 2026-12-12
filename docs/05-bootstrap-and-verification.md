# 05 — Bootstrap Monitoring, Handover & Post-Install Verification

## 5.1 Two-Stage Ignition & Control-Plane Handover Flow

```mermaid
flowchart LR
    S1["Stage 1: Bastion HTTP (:8080)<br/>VMs boot RHCOS 5.0.3 Live ISO<br/>Pull bootstrap/master/worker.ign<br/>Write to /dev/vda & reboot"] --> S2["Stage 2: Bootstrap MCS (:22623)<br/>ocp-bootstrap pulls OCP 5.0.4<br/>Starts etcd-bootstrap & MCS :22623<br/>Masters pull full Ignition via VIP<br/>Pivot RHCOS Live -> RHCOS 10.2"]
    S2 --> S3["Stage 3: Master Takeover (:6443)<br/>3-node etcd & kube-apiserver UP<br/>wait-for bootstrap-complete finishes<br/>Remove bootstrap from HAProxy & VM<br/>Delete /var/www/html/bootstrap.ign"]
    S3 --> S4["Stage 4: Worker CSRs & Ready<br/>Workers pull config from Masters<br/>Approve Wave 1 (client) & Wave 2 (serving)<br/>Ingress Routers (:80/:443) & Console UP<br/>All ClusterOperators Available"]
```

---

## 5.2 Monitoring & Handover Checks (from `bastion-01`)

### Check 1: Confirm HTTP 200 Ignition Pulls in Nginx Logs

```bash
tail -n 12 /var/log/nginx/access.log
```

### Check 2: Verify Bootstrap Services & HAProxy Backend Health

```bash
ssh -i /root/.ssh/id_rsa core@192.168.50.113 \
  "systemctl is-active release-image.service bootkube.service kubelet.service"

ssh -i /root/.ssh/id_rsa core@192.168.50.113 "journalctl -u bootkube.service -f"

# Check HAProxy backend status via CSV stats endpoint
curl -s -u "admin:<CHANGE_ME_STRONG_PASSWORD>" \
  "http://192.168.50.105:8000/monitoring;csv" | \
  awk -F',' 'NR>1 && $2!="FRONTEND" && $2!="BACKEND" {printf "%-28s %-16s %-10s %-8s (sessions: %s)\n", $1, $2, $18, $37, $8}'
```

### Check 3: Wait for Bootstrap Complete, Retire Bootstrap & Harden Bastion

```bash
openshift-install wait-for bootstrap-complete --dir=/opt/ocp/5.0.4/install-dir --log-level=info
```

Once `INFO It is now safe to remove the bootstrap resources` appears:

1. **Remove `ocp-bootstrap` from BOTH `haproxy-01` and `haproxy-02`:**
   ```bash
   sed -i 's/^[[:space:]]*server ocp-bootstrap/#    server ocp-bootstrap/' /etc/haproxy/haproxy.cfg
   haproxy -c -f /etc/haproxy/haproxy.cfg && systemctl reload haproxy
   ```
2. **Delete sensitive `bootstrap.ign` from Bastion Nginx:**
   ```bash
   rm -f /var/www/html/bootstrap.ign /var/www/html/b
   ```
3. **Shut down and delete the temporary `ocp-virt-bootstrap` VM on `kvm-host-01`.**

### Check 4: Approve Two Waves of Worker CSRs & Wait for Install Complete

```bash
export KUBECONFIG=/opt/ocp/5.0.4/install-dir/auth/kubeconfig

# Wave 1 (kubelet client CSRs):
oc get csr
oc get csr -o go-template='{{range .items}}{{if not .status}}{{.metadata.name}}{{"\n"}}{{end}}{{end}}' | \
  xargs --no-run-if-empty oc adm certificate approve

# Wait ~45 seconds, then approve Wave 2 (kubelet-serving CSRs):
oc get csr -o go-template='{{range .items}}{{if not .status}}{{.metadata.name}}{{"\n"}}{{end}}{{end}}' | \
  xargs --no-run-if-empty oc adm certificate approve

openshift-install wait-for install-complete --dir=/opt/ocp/5.0.4/install-dir --log-level=info
```

---

## 5.3 Post-Installation Verification

```bash
oc get clusterversion
oc get nodes -o wide
oc get mcp
oc get pods -n openshift-etcd -l app=etcd -o wide
oc get pods -n openshift-ingress -o wide
oc get co
```

Expected healthy state:
- `clusterversion`: `5.0.4`, `AVAILABLE=True`, `PROGRESSING=False`
- `nodes`: all 3 masters (`control-plane,master`) and 2 workers (`worker`) `Ready` on `v1.36.6` / RHCOS `10.2`
- `mcp`: `master` (`3/3`) and `worker` (`2/2`) `UPDATED=True`, `DEGRADED=False`
- `etcd`: 3 pods `5/5 Running`
- `openshift-ingress`: 2 `router-default` pods `2/2 Running` across `ocp-worker-01` and `ocp-worker-02`
- `co`: all ClusterOperators `AVAILABLE=True`, `PROGRESSING=False`, `DEGRADED=False`

Access the OpenShift Web Console at `https://console-openshift-console.apps.ocp-virt.example.com` using username `kubeadmin` and the password stored in `/opt/ocp/5.0.4/install-dir/auth/kubeadmin-password` on `bastion-01`.
