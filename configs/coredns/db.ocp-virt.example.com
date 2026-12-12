$TTL 1D
$ORIGIN ocp-virt.example.com.
@       IN SOA  core-dns-01.ocp-virt.example.com. hostmaster.ocp-virt.example.com. (
                        2026121001 ; serial (YYYYMMDDNN)
                        7200       ; refresh
                        3600       ; retry
                        1209600    ; expire
                        3600 )     ; minimum

        IN NS   core-dns-01.ocp-virt.example.com.

; Infrastructure Nodes
bastion-01      IN A    192.168.50.101
core-dns-01     IN A    192.168.50.102
haproxy-01      IN A    192.168.50.103
haproxy-02      IN A    192.168.50.104
ntp-01          IN A    192.168.50.106

; OpenShift API & Wildcard Ingress (Keepalived Floating VIP)
api             IN A    192.168.50.105
api-int         IN A    192.168.50.105
*.apps          IN A    192.168.50.105

; Control Plane Nodes
ocp-master-01   IN A    192.168.50.108
ocp-master-02   IN A    192.168.50.109
ocp-master-03   IN A    192.168.50.110

; Compute / Worker Nodes (Day-0 KVM)
ocp-worker-01   IN A    192.168.50.111
ocp-worker-02   IN A    192.168.50.112

; Temporary Bootstrap Node (Remove after bootstrap completes)
ocp-bootstrap   IN A    192.168.50.113

; Day-2 Physical Bare-Metal Workers (Uncomment when scaling out)
; ocp-worker-03 IN A    192.168.50.114
; ocp-worker-04 IN A    192.168.50.115
