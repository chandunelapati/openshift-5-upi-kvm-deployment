# 07 — Day-2 Storage Integration (NetApp Trident ONTAP SAN/FCP) & OVE Alert Remediation

This guide covers integrating **NetApp Trident Operator (`v26.10.2`)** with **ONTAP SAN over 32 Gbps Fibre Channel (FCP)** on physical bare-metal workers to enable **ReadWriteMany (`RWX`) Block Live Migration** for OpenShift Virtualization (OVE), and resolving default OVE platform alerts.

---

## 7.1 Verify Fibre Channel HBAs & Multipath on Bare-Metal Workers

Before applying Trident configs, verify that dual-port 32G FC HBAs are online and `multipathd` is active on your bare-metal workers (`ocp-worker-03`, `ocp-worker-04`):

```bash
# Example check via oc debug node/<worker-fqdn>:
# chroot /host
# systool -c fc_host -v | grep -E "Class Device|port_name|port_state|speed"
# systemctl is-active multipathd
#
# Expected example WWPNs (zone these to your ONTAP FC SVM LIFs & add to igroup 'openshiftcluster'):
#   ocp-worker-03 (192.168.50.114): host6=0x2100000000000001, host7=0x2100000000000002 (Online, 32 Gbit)
#   ocp-worker-04 (192.168.50.115): host6=0x2100000000000003, host7=0x2100000000000004 (Online, 32 Gbit)
```

Confirm Trident pods are healthy in the `trident` namespace (`trident-controller` and `trident-node-linux` DaemonSet running across nodes).

---

## 7.2 Configure `TridentBackendConfig` (`ontap-san` / `fcp`)

1. Create the ONTAP credentials Secret in the `trident` namespace:

```bash
oc create secret generic netapp-ontap-san-secret \
  -n trident \
  --from-literal=username=<ONTAP_SVM_USER> \
  --from-literal=password=<ONTAP_SVM_PASSWORD>
```

2. Customize and apply [`configs/storage/trident-backend-config.yaml`](../configs/storage/trident-backend-config.yaml):

```bash
oc apply -f configs/storage/trident-backend-config.yaml

# Verify backend binds cleanly
oc get tbc -n trident
# Expected: PHASE=Bound  STATUS=Success  STORAGE DRIVER=ontap-san
```

---

## 7.3 Configure Default Virtualization `StorageClass` (`RWX` + `Block` Live Migration)

Apply [`configs/storage/storageclass-ontap-san.yaml`](../configs/storage/storageclass-ontap-san.yaml), which sets both the cluster default StorageClass annotation and the KubeVirt default virtualization StorageClass annotation:

```bash
oc apply -f configs/storage/storageclass-ontap-san.yaml
```

If annotating an existing StorageClass in place:

```bash
oc annotate sc netapp-ontap-san-fc \
  storageclass.kubernetes.io/is-default-class="true" \
  storageclass.kubevirt.io/is-default-virt-class="true" --overwrite
```

Verify that CDI automatically recognizes `ReadWriteMany` + `Block` for VM Live Migration:

```bash
oc get storageprofile netapp-ontap-san-fc -o jsonpath='{.status.claimPropertySets}{"\n"}'
# Expected output:
# [{"accessModes":["ReadWriteMany"],"volumeMode":"Block"}]
```

---

## 7.4 Resolving Default OpenShift Virtualization Platform Alerts

Fresh OpenShift 5.0.4 + OpenShift Virtualization clusters typically surface two platform alerts until storage and optional observability/descheduler operators are configured:

1. **`CDINoDefaultStorageClass`:**
   Resolved by annotating your default StorageClass with both `storageclass.kubernetes.io/is-default-class="true"` and `storageclass.kubevirt.io/is-default-virt-class="true"` (Step 7.3 above).

2. **`VirtPlatformAutopilotDependencyMissing`:**
   Triggered when optional CRDs (`uiplugins.observability.openshift.io`, `persesdashboards.perses.dev`, `kubedeschedulers.operator.openshift.io`) are not installed.
   - Install **`cluster-observability-operator`** from `redhat-operators` (channel `stable`, namespace `openshift-cluster-observability-operator`) to provide `UIPlugin` and `PersesDashboard` CRDs.
   - Install **`cluster-kube-descheduler-operator`** from `redhat-operators` (channel `stable`, namespace `openshift-kube-descheduler-operator`) to provide `KubeDescheduler` CRD for LoadAware VM scheduling.

Verify all three CRDs are registered and detected by `virt-platform-autopilot`:

```bash
oc get crd uiplugins.observability.openshift.io \
  persesdashboards.perses.dev \
  kubedeschedulers.operator.openshift.io
```
