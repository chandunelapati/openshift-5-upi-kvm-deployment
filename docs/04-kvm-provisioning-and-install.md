# 04 — KVM VM Provisioning & RHCOS Node Installation (All 3 Methods)

## 4.1 Provision Bootstrap, Master & Worker VMs on `kvm-host-01`

Run on the KVM hypervisor (`kvm-host-01`) with the RHCOS Live ISO staged at `/var/lib/libvirt/images/iso/rhcos-5.0.3-x86_64-live-iso.x86_64.iso`:

```bash
mkdir -p \
  /data/images/ocp-virt-bootstrap \
  /data/images/ocp-virt-MASTER-01 \
  /data/images/ocp-virt-MASTER-02 \
  /data/images/ocp-virt-MASTER-03 \
  /data/images/ocp-virt-WORKER-01 \
  /data/images/ocp-virt-WORKER-02

for VM in ocp-virt-bootstrap ocp-virt-MASTER-01 ocp-virt-MASTER-02 ocp-virt-MASTER-03 ocp-virt-WORKER-01 ocp-virt-WORKER-02; do
  DISK_SLUG=$(echo "$VM" | tr '[:upper:]' '[:lower:]')
  virt-install \
    --name "$VM" \
    --memory 16384 --vcpus 8 --cpu host-passthrough \
    --disk path="/data/images/${VM}/${DISK_SLUG}-os.qcow2",size=150,format=qcow2,bus=virtio \
    --cdrom /var/lib/libvirt/images/iso/rhcos-5.0.3-x86_64-live-iso.x86_64.iso \
    --os-variant rhel9.0 --network network=br-ocp-mgmt,model=virtio \
    --graphics vnc,listen=0.0.0.0 --boot cdrom,hd --noautoconsole
done
```

---

## 4.2 Method 1 — Fast 3-Line HTTP Auto-Install Script (Recommended for VNC Consoles)

Boot each VM from the RHCOS Live ISO until `[core@localhost ~]$` appears, assign temporary IP `.250`, and pipe the Bastion script directly to `sudo sh` (the script immediately flushes `.250`, applies the permanent static IP/DNS/hostname, and runs `coreos-installer`):

```bash
# Step 1: Check NIC name and assign temporary IP (.250)
ip -br l
sudo ip l set enp1s0 up
sudo ip a a 192.168.50.250/24 dev enp1s0

# Step 2: Run the matching node script and reboot:
# Bootstrap (.113):  curl 192.168.50.101/b  | sudo sh && sudo reboot
# Master 01 (.108):  curl 192.168.50.101/m1 | sudo sh && sudo reboot
# Master 02 (.109):  curl 192.168.50.101/m2 | sudo sh && sudo reboot
# Master 03 (.110):  curl 192.168.50.101/m3 | sudo sh && sudo reboot
# Worker 01 (.111):  curl 192.168.50.101/w1 | sudo sh && sudo reboot
# Worker 02 (.112):  curl 192.168.50.101/w2 | sudo sh && sudo reboot
```

> If a VM boots back into the Live ISO after rebooting, disconnect the virtual CD-ROM (`Virtual Hardware Details -> SATA CDROM 1 -> Disconnect`) and reboot.

---

## 4.3 Method 2 — Interactive `nmtui` + `coreos-installer`

Ideal for bare-metal iLO/iDRAC consoles or standalone VMs without helper scripts:

1. Run `sudo nmtui` -> **Edit a connection** -> select active NIC (`enp1s0`) -> set **IPv4 CONFIGURATION** to `Manual`:
   - **Addresses:** `<NODE_IP>/24` (e.g., `192.168.50.108/24`)
   - **Gateway:** `192.168.50.1`
   - **DNS servers:** `192.168.50.102`
   - **Search domains:** `ocp-virt.example.com`
   - Check `[X] Automatically connect` and `[X] Require IPv4 addressing`
2. Go to **Activate a connection** -> Deactivate & Activate the NIC.
3. Go to **Set system hostname** -> enter node FQDN (e.g., `ocp-master-01.ocp-virt.example.com`).
4. Verify IP, disk, and Ignition reachability, then install:

```bash
ip -br a && lsblk
curl -I http://192.168.50.101:8080/master.ign

# Replace /dev/vda with /dev/sda or /dev/nvme0n1 on bare-metal, and adjust <role>.ign
sudo coreos-installer install /dev/vda \
  --copy-network --insecure-ignition \
  --ignition-url http://192.168.50.101:8080/master.ign
sudo reboot
```

---

## 4.4 Method 3 — Direct `nmcli` CLI Block & Unattended GRUB Kernel Boot Args

### Standalone `nmcli` Block (for paste-capable `virsh console` / HTML5 iLO/iDRAC)

```bash
NODE_FQDN="ocp-master-01.ocp-virt.example.com"
NODE_IP="192.168.50.108/24"
IGN_FILE="master.ign"
DISK="/dev/vda"   # Verify with lsblk (/dev/sda or /dev/nvme0n1 on bare-metal)

CON=$(nmcli -t -f NAME,TYPE con show | awk -F: '$2=="802-3-ethernet"{print $1; exit}')
sudo hostnamectl set-hostname "$NODE_FQDN"
sudo nmcli con mod "$CON" ipv4.method manual ipv4.addresses "$NODE_IP" \
  ipv4.gateway 192.168.50.1 ipv4.dns 192.168.50.102 \
  ipv4.dns-search ocp-virt.example.com connection.autoconnect yes
sudo nmcli con up "$CON"
sudo coreos-installer install "$DISK" --copy-network --insecure-ignition \
  --ignition-url "http://192.168.50.101:8080/${IGN_FILE}"
sudo reboot
```

### Alternative: Unattended GRUB Kernel Boot Arguments

At the RHCOS ISO boot screen, press `TAB` (BIOS) or `e` (UEFI) and append (adjusting IP, FQDN, NIC, disk, and `.ign` URL per node):

```text
ip=192.168.50.108::192.168.50.1:255.255.255.0:ocp-master-01.ocp-virt.example.com:enp1s0:none nameserver=192.168.50.102 coreos.inst.install_dev=/dev/vda coreos.inst.ignition_url=http://192.168.50.101:8080/master.ign coreos.inst.insecure
```
