#!/bin/bash
# Generates short HTTP auto-install scripts (/var/www/html/b, m1..m3, w1..w4)
# for RHCOS Live ISO consoles where clipboard paste is disabled (e.g., virt-manager VNC).
# Supports both KVM VMs (auto-detect NIC/disk) and multi-NIC/multi-disk bare-metal servers.
set -euo pipefail

IGN_HOST="192.168.50.101"
IGN_PORT="8080"
SUBNET_PREFIX="192.168.50."
CIDR_PREFIX="24"
GATEWAY="192.168.50.1"
DNS_SERVER="192.168.50.102"
DOMAIN="ocp-virt.example.com"
WEB_ROOT="/var/www/html"

create_script() {
    local SHORT="$1"
    local FQDN="$2"
    local IP="$3"
    local IGN="$4"
    local CUSTOM_NIC="${5:-}"
    local CUSTOM_DISK="${6:-}"
    local FULL_IGN_URL="http://${IGN_HOST}:${IGN_PORT}/${IGN}"

    cat > "${WEB_ROOT}/${SHORT}" <<EOF
#!/bin/bash
set -euo pipefail
echo "========================================================"
echo " Configuring ${FQDN} (${IP}) -> ${IGN}"
echo "========================================================"

NIC="${CUSTOM_NIC}"
if [ -z "\$NIC" ]; then
    NIC=\$(ip -o -4 addr show | awk -v pfx="${SUBNET_PREFIX}" 'index(\$4, pfx) == 1 {print \$2; exit}')
fi
if [ -z "\$NIC" ]; then
    NIC=\$(nmcli -t -f DEVICE,TYPE dev | awk -F: '\$2=="ethernet"{print \$1; exit}')
fi
if [ -z "\$NIC" ]; then
    echo "ERROR: Could not detect Ethernet NIC."
    exit 1
fi
echo "Detected NIC : \$NIC"

CON=\$(nmcli -t -f NAME,DEVICE con show | awk -F: -v d="\$NIC" '\$2==d{print \$1; exit}')
if [ -z "\$CON" ]; then
    nmcli con add type ethernet ifname "\$NIC" con-name "\$NIC"
    CON="\$NIC"
fi
echo "Detected Profile: \$CON"

hostnamectl set-hostname ${FQDN}
nmcli con mod "\$CON" \\
    connection.interface-name "\$NIC" \\
    ipv4.method manual \\
    ipv4.addresses ${IP}/${CIDR_PREFIX} \\
    ipv4.gateway ${GATEWAY} \\
    ipv4.dns ${DNS_SERVER} \\
    ipv4.dns-search ${DOMAIN} \\
    ipv6.method ignore \\
    connection.autoconnect yes

ip addr flush dev "\$NIC" || true
nmcli con up "\$CON"
sleep 2

DISK="${CUSTOM_DISK}"
if [ -z "\$DISK" ]; then
    for cand in /dev/vda /dev/sda /dev/nvme0n1; do
        if [ -b "\$cand" ]; then
            DISK="\$cand"
            break
        fi
    done
fi
if [ -z "\$DISK" ] || [ ! -b "\$DISK" ]; then
    echo "ERROR: Target disk '\$DISK' not found! Run lsblk to verify."
    exit 1
fi
echo "Target Disk: \$DISK"

coreos-installer install "\$DISK" \\
    --copy-network \\
    --insecure-ignition \\
    --ignition-url ${FULL_IGN_URL}

echo "========================================================"
echo " SUCCESS: ${FQDN} (${IP}) installed to \$DISK!"
echo " Now run: sudo reboot (or sudo poweroff & detach ISO)"
echo "========================================================"
EOF

    chown www-data:www-data "${WEB_ROOT}/${SHORT}"
    chmod 644 "${WEB_ROOT}/${SHORT}"
    echo "Generated ${WEB_ROOT}/${SHORT} -> ${FQDN} (${IP}) | NIC=${CUSTOM_NIC:-auto} | DISK=${CUSTOM_DISK:-auto}"
}

# ==============================================================================
# Day-0 KVM Cluster Nodes
# Format: create_script "<short>" "<fqdn>" "<ip>" "<ign_file>" "[custom_nic]" "[custom_disk]"
# ==============================================================================
create_script "b"  "ocp-bootstrap.${DOMAIN}" "192.168.50.113" "bootstrap.ign"
create_script "m1" "ocp-master-01.${DOMAIN}" "192.168.50.108" "master.ign"
create_script "m2" "ocp-master-02.${DOMAIN}" "192.168.50.109" "master.ign"
create_script "m3" "ocp-master-03.${DOMAIN}" "192.168.50.110" "master.ign"
create_script "w1" "ocp-worker-01.${DOMAIN}" "192.168.50.111" "worker.ign"
create_script "w2" "ocp-worker-02.${DOMAIN}" "192.168.50.112" "worker.ign"

# ==============================================================================
# Day-2 Physical Bare-Metal Workers (Uncomment and adjust NIC/DISK when scaling)
# ==============================================================================
# create_script "w3" "ocp-worker-03.${DOMAIN}" "192.168.50.114" "worker.ign" "eno16895" "/dev/sda"
# create_script "w4" "ocp-worker-04.${DOMAIN}" "192.168.50.115" "worker.ign" "eno16895" "/dev/sda"
