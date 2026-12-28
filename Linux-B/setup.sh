#!/bin/sh

set -eu

# ============================================================
# Linux B - Hospital B
# Child Authoritative DNS Server
# ============================================================

# ============================================================
# [1] Configure OpenRC networking
# ============================================================

printf '\n[1] Configuring networking\n'

mkdir -p /etc/network

if [ ! -s /etc/network/interfaces ]; then
    cat > /etc/network/interfaces <<'EOF'
auto lo
iface lo inet loopback
EOF
fi

rc-service networking start

echo "OK: Networking started."

# ============================================================
# [2] Enable network interfaces
# ============================================================

printf '\n[2] Enabling network interfaces\n'

ip link set lo up
ip link set eth0 up
ip link set eth1 up

echo "OK: Interfaces enabled."

# ============================================================
# [3] Configure internal network
# ============================================================

printf '\n[3] Configuring static IPv4\n'

ip addr replace 10.40.0.132/28 dev eth0

echo "OK: Static IPv4 configured."

# ============================================================
# [4] Configure NAT and DHCP
# ============================================================

printf '\n[4] Configuring DHCP\n'

udhcpc -i eth1 -n -q

echo "OK: DHCP completed."

# ============================================================
# [5] Configure internal routing
# ============================================================

printf '\n[5] Configuring routing\n'

ip route replace 10.40.0.0/24 via 10.40.0.129 dev eth0

echo "OK: Internal route configured."

# ============================================================
# [6] Display network configuration
# ============================================================

printf '\n[6] Network configuration\n'

ip -4 addr
ip route
